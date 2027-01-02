//
//  ReaderBenchmarks.swift
//  CoreFoundationKitBenchmarks
//
//  Copyright (c) 2026 Kang Jaehong
//  SPDX-License-Identifier: Apache-2.0
//

import Benchmark
import CoreFoundation
import CoreFoundationKit
import Foundation

/// What a reader makes of what it reads: a value of its own for every object, the way a
/// property list or a keychain item's attributes are read.
private enum Value {
    case string(String)
    case boolean(Bool)
    case integer(Int64)
    case real(Double)
    case data(Data)
    case date(Date)
    case array([Value])
    case dictionary([String: Value])
}

/// What the reader throws for an object it has no case for, which ends the walk it was met in.
private struct NotAValue: Error {}

extension Value {
    /// Creates a value from an object read through the sequences: every element is claimed to
    /// be handed over, and released once a value has been made of it.
    fileprivate init(_ value: CoreFoundationValue) throws(NotAValue) {
        switch value {
        case .string(let string):
            self = .string(string as String)
        case .boolean(let boolean):
            self = .boolean(boolean)
        case .number(let number):
            self = try Value(CoreFoundationValue.Number(number))
        case .data(let data):
            self = .data(data as Data)
        case .date(let date):
            self = .date(date as Date)
        case .array(let elements):
            var values = [Value]()
            values.reserveCapacity(elements.count)

            for element in elements {
                values.append(try Value(element))
            }

            self = .array(values)
        case .dictionary(let elements):
            var result = [String: Value](minimumCapacity: elements.count)

            for (key, value) in elements {
                guard case .string(let key) = key else { throw NotAValue() }

                result[key as String] = try Value(value)
            }

            self = .dictionary(result)
        case .other:
            throw NotAValue()
        }
    }

    /// Creates a value from an object read by borrowing whatever it holds. The object itself
    /// is owned, as one a framework returned is, so it is told apart here and its elements
    /// where they are borrowed.
    fileprivate init(borrowingElementsOf value: CoreFoundationValue) throws(NotAValue) {
        switch value {
        case .array(let elements):
            var values = [Value]()
            values.reserveCapacity(elements.count)

            try elements.borrowingForEach { element throws(NotAValue) in
                values.append(try Value(element))
            }

            self = .array(values)
        case .dictionary(let elements):
            var result = [String: Value](minimumCapacity: elements.count)

            try elements.borrowingForEach { key, value throws(NotAValue) in
                guard case .string(let key) = key else { throw NotAValue() }

                result[key.withObject { $0 as String }] = try Value(value)
            }

            self = .dictionary(result)
        default:
            try self.init(value)
        }
    }

    /// Creates a value from an element borrowed from the collection that holds it, and from
    /// what it holds in turn.
    fileprivate init(_ value: borrowing CoreFoundationValue.Borrowed) throws(NotAValue) {
        switch value {
        case .string(let string):
            self = .string(string.withObject { $0 as String })
        case .boolean(let boolean):
            self = .boolean(boolean)
        case .number(let number):
            self = try Value(number.value)
        case .data(let data):
            self = .data(data.withObject { $0 as Data })
        case .date(let date):
            self = .date(date.withObject { $0 as Date })
        case .array(let elements):
            var values = [Value]()
            values.reserveCapacity(elements.count)

            try elements.borrowingForEach { element throws(NotAValue) in
                values.append(try Value(element))
            }

            self = .array(values)
        case .dictionary(let elements):
            var result = [String: Value](minimumCapacity: elements.count)

            try elements.borrowingForEach { key, value throws(NotAValue) in
                guard case .string(let key) = key else { throw NotAValue() }

                result[key.withObject { $0 as String }] = try Value(value)
            }

            self = .dictionary(result)
        case .other:
            throw NotAValue()
        }
    }

    /// Creates the case that holds a number, read the same way however the number was come
    /// by.
    private init(_ number: CoreFoundationValue.Number?) throws(NotAValue) {
        switch number {
        case .integer(let integer)?: self = .integer(integer)
        case .floatingPoint(let real)?: self = .real(real)
        default: throw NotAValue()
        }
    }

    /// The number of values an array holds, and none for anything else. This is what is handed
    /// to the harness: the reading is the work, and a number says it happened.
    fileprivate var elementCount: Int {
        if case .array(let values) = self { values.count } else { 0 }
    }
}

/// How many dictionaries the arrays hold. One is a walk inside a walk and nothing else; sixteen
/// is where what each inner walk costs is most of the number.
private let recordCounts = [1, 16]

/// An array of dictionaries CoreFoundation owns, each one a record as a framework hands one
/// back: strings too long for a tagged pointer, numbers, dates, data, and a boolean.
private func makeRecords(count: Int) -> CFArray {
    NSArray(array: (0..<count).map { index -> NSDictionary in
        let record = NSMutableDictionary()

        record[NSString(string: "identifier of the record")] = NSNumber(value: index)
        record[NSString(string: "name of the record")] =
            NSString(string: "the \(index)th record of the array")
        record[NSString(string: "comment of the record")] =
            NSString(string: "a comment that is too long for a tagged pointer")
        record[NSString(string: "created")] =
            NSDate(timeIntervalSinceReferenceDate: 800_000_000.25 + Double(index))
        record[NSString(string: "modified")] =
            NSDate(timeIntervalSinceReferenceDate: 800_000_100.5 + Double(index))
        record[NSString(string: "payload")] =
            NSData(data: Data(repeating: UInt8(truncatingIfNeeded: index), count: 32))
        record[NSString(string: "weight")] = NSNumber(value: 0.5 + Double(index))
        record[NSString(string: "flagged")] = kCFBooleanTrue

        return NSDictionary(dictionary: record)
    })
}

/// What reading collections inside a collection costs a reader that makes a value of its own
/// out of everything it meets, through the sequences and by borrowing.
///
/// The walks measured with the collections only tell each element apart, from a closure small
/// enough that a walk is inlined into whoever calls it whatever asks for that. A reader is the
/// other case: its closure is the reader itself, inlined into the outer walk, and the inner
/// walk is called from inside it, in a function that has grown large by then. That call is
/// where a walk was once left out of line, reaching the reader's closure through a thunk for
/// every pair, and reading by borrowing measured as more work than reading through the
/// sequences. These are here so that it shows if it happens again: by borrowing is the
/// smaller number.
func registerReaderBenchmarks() {
    for recordCount in recordCounts {
        Benchmark("Read an array of \(recordCount) dictionaries") { benchmark, records in
            for _ in benchmark.scaledIterations {
                blackHole(try Value(CoreFoundationValue(unchecked: records)).elementCount)
            }
        } setup: {
            makeRecords(count: recordCount)
        }

        Benchmark("Read an array of \(recordCount) dictionaries by borrowing") {
            benchmark, records in
            for _ in benchmark.scaledIterations {
                blackHole(
                    try Value(borrowingElementsOf: CoreFoundationValue(unchecked: records))
                        .elementCount
                )
            }
        } setup: {
            makeRecords(count: recordCount)
        }
    }
}

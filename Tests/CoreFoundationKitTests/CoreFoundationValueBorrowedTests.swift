//
//  CoreFoundationValueBorrowedTests.swift
//  CoreFoundationKit
//
//  Copyright (c) 2026 Kang Jaehong
//  SPDX-License-Identifier: Apache-2.0
//

import CoreFoundation
import CoreFoundationKit
import Foundation
import Testing

/// What a walk that borrows its elements hands over, and where it stops.
///
/// That a borrowed value cannot leave the walk is the compiler's to hold and nothing here can
/// test it: the code that would is code that does not build.
@Suite
struct CoreFoundationValueBorrowedTests {
    /// What a test stops a walk with.
    private struct Stop: Error, Equatable {}

    /// The view of an array a framework handed back.
    private func arrayView(_ object: AnyObject) -> CoreFoundationValue.ArrayView? {
        if case .array(let view) = CoreFoundationValue(unchecked: object) { view } else { nil }
    }

    /// The view of a dictionary a framework handed back.
    private func dictionaryView(_ object: AnyObject) -> CoreFoundationValue.DictionaryView? {
        if case .dictionary(let view) = CoreFoundationValue(unchecked: object) { view } else { nil }
    }

    /// The name of the case of every element of an array, in order.
    private func caseNames(in view: CoreFoundationValue.ArrayView) -> [String] {
        var names = [String]()

        view.borrowingForEach { names.append($0.caseName) }

        return names
    }

    // MARK: - Arrays

    /// The elements come in the array's order, each already told apart, and each is the object
    /// the array holds and not a copy of it.
    @Test
    func borrowsTheElementsOfAnArrayInOrder() throws {
        let objects: [AnyObject] = [NSString(string: "one"), NSNumber(value: 2), NSNull()]
        let view = try #require(arrayView(NSArray(array: objects)))
        var borrowed = [AnyObject]()

        view.borrowingForEach { element in
            switch element {
            case .string(let string):
                string.withObject { borrowed.append($0) }
            case .number(let number):
                number.withObject { borrowed.append($0) }
            case .other(let other):
                other.withObject { borrowed.append($0) }
            default:
                break
            }
        }

        // Compared outside the expectations: one that is handed an `AnyObject` on either side of
        // `===` brings the compiler down.
        let areTheObjects =
            borrowed.count == 3 && borrowed[0] === objects[0] && borrowed[1] === objects[1]
            && borrowed[2] === objects[2]

        #expect(caseNames(in: view) == ["string", "number", "other"])
        #expect(areTheObjects)
    }

    /// Every case a sequence tells apart is told apart here, a boolean as the value it stands
    /// for.
    @Test
    func tellsEveryCaseApart() throws {
        let view = try #require(
            arrayView(
                NSArray(array: [
                    NSString(string: "one"),
                    kCFBooleanTrue as Any,
                    kCFBooleanFalse as Any,
                    NSNumber(value: 1),
                    NSData(),
                    NSDate(),
                    NSArray(),
                    NSDictionary(),
                    NSNull(),
                ])
            )
        )
        var booleans = [Bool]()

        view.borrowingForEach { element in
            if case .boolean(let boolean) = element { booleans.append(boolean) }
        }

        #expect(
            caseNames(in: view) == [
                "string", "boolean", "boolean", "number", "data", "date", "array", "dictionary",
                "other",
            ]
        )
        #expect(booleans == [true, false])
    }

    /// An array with nothing in it is walked without the closure being called.
    @Test
    func borrowsNothingFromAnEmptyArray() throws {
        let view = try #require(arrayView(NSArray()))

        #expect(caseNames(in: view).isEmpty)
    }

    /// A Swift array a caller built by hand crosses into an object of Swift's own class, which
    /// answers CoreFoundation through messages rather than being read directly.
    @Test
    func borrowsTheElementsOfABridgedSwiftArray() throws {
        let view = try #require(arrayView(["one", 2, 3.5] as [Any] as AnyObject))

        #expect(caseNames(in: view) == ["string", "number", "number"])
    }

    /// A collection inside a collection is a view in turn, of the object the outer one holds,
    /// and borrows its own elements.
    @Test
    func borrowsACollectionInsideACollection() throws {
        let inner = NSArray(array: ["one", "two"])
        let keyed = NSDictionary(dictionary: ["key": 1])
        let view = try #require(arrayView(NSArray(array: [inner, keyed])))
        var counts = [Int]()
        var names = [String]()
        var areTheObjects = [Bool]()

        view.borrowingForEach { element in
            switch element {
            case .array(let array):
                counts.append(array.count)
                areTheObjects.append(array.base.withObject { $0 === inner })
                array.borrowingForEach { names.append($0.caseName) }
            case .dictionary(let dictionary):
                counts.append(dictionary.count)
                areTheObjects.append(dictionary.base.withObject { $0 === keyed })
                dictionary.borrowingForEach { key, value in
                    names.append(key.caseName)
                    names.append(value.caseName)
                }
            default:
                break
            }
        }

        #expect(counts == [2, 1])
        #expect(names == ["string", "string", "string", "number"])
        #expect(areTheObjects == [true, true])
    }

    // MARK: - Dictionaries

    /// The keys and values are read out onto the stack for a dictionary small enough and onto
    /// the heap for a larger one, so each key has to come with its own value on either side of
    /// where one gives way to the other, and well past it.
    @Test(arguments: [0, 1, 7, 8, 9, 64, 65, 200])
    func pairsEachKeyWithItsValue(count: Int) throws {
        let objects = NSMutableDictionary()

        for index in 0..<count {
            objects[NSString(string: "key \(index)")] = NSNumber(value: index)
        }

        let view = try #require(dictionaryView(NSDictionary(dictionary: objects)))

        #expect(view.count == count)
        #expect(integersByKey(in: view) == expectedIntegersByKey(count: count))
    }

    /// A Swift dictionary a caller built by hand answers CoreFoundation through messages, and
    /// its pairs come out the same.
    @Test(arguments: [0, 1, 8, 9, 64, 65])
    func pairsEachKeyWithItsValueInABridgedSwiftDictionary(count: Int) throws {
        var dictionary = [String: Any]()

        for index in 0..<count {
            dictionary["key \(index)"] = index
        }

        let view = try #require(dictionaryView(dictionary as AnyObject))

        #expect(view.count == count)
        #expect(integersByKey(in: view) == expectedIntegersByKey(count: count))
    }

    /// A key that is not a string is handed over as what it is, for the reader to say what such
    /// a key means.
    @Test
    func handsOverAKeyThatIsNotAString() throws {
        let view = try #require(
            dictionaryView(NSDictionary(dictionary: [NSNumber(value: 1): NSString(string: "one")]))
        )
        var names = [String]()

        view.borrowingForEach { key, value in
            names.append(key.caseName)
            names.append(value.caseName)
        }

        #expect(names == ["number", "string"])
    }

    /// The integers a dictionary of `count` pairs is made to hold, by key.
    private func expectedIntegersByKey(count: Int) -> [String: Int64] {
        Dictionary(uniqueKeysWithValues: (0..<count).map { ("key \($0)", Int64($0)) })
    }

    /// The integers a dictionary holds, by key, read through a walk that borrows them.
    private func integersByKey(in view: CoreFoundationValue.DictionaryView) -> [String: Int64] {
        var read = [String: Int64]()

        view.borrowingForEach { key, value in
            guard
                case .string(let key) = key,
                case .number(let number) = value,
                case .integer(let integer)? = number.value
            else {
                Issue.record("A key or a value was read as something else")
                return
            }

            read[key.withObject { $0 as String }] = integer
        }

        return read
    }

    // MARK: - Stopping

    /// A walk ends at the element the reader throws for, and the error is the reader's own,
    /// with its type.
    @Test
    func stopsAnArrayWhereTheReaderThrows() throws {
        let view = try #require(arrayView(NSArray(array: ["a", "b", "c", "d"])))
        var visited = 0

        #expect(throws: Stop()) {
            try view.borrowingForEach { _ throws(Stop) in
                visited += 1

                if visited == 2 { throw Stop() }
            }
        }
        #expect(visited == 2)
    }

    /// A dictionary's walk ends the same way, on either side of where its keys and values move
    /// from the stack to the heap.
    @Test(arguments: [4, 200])
    func stopsADictionaryWhereTheReaderThrows(count: Int) throws {
        let objects = NSMutableDictionary()

        for index in 0..<count {
            objects[NSString(string: "key \(index)")] = NSNumber(value: index)
        }

        let view = try #require(dictionaryView(NSDictionary(dictionary: objects)))
        var visited = 0

        #expect(throws: Stop()) {
            try view.borrowingForEach { _, _ throws(Stop) in
                visited += 1

                if visited == 2 { throw Stop() }
            }
        }
        #expect(visited == 2)
    }

    /// An error thrown while walking a collection inside a collection ends the outer walk too.
    @Test
    func stopsTheOuterWalkWhereAnInnerOneThrows() throws {
        let view = try #require(
            arrayView(
                NSArray(array: [
                    NSArray(array: ["a", "b"]),
                    NSDictionary(dictionary: ["key": 1]),
                    NSString(string: "never reached"),
                ])
            )
        )
        var visited = [String]()

        #expect(throws: Stop()) {
            try view.borrowingForEach { element throws(Stop) in
                visited.append(element.caseName)

                switch element {
                case .array(let array):
                    // Walked to its end, which the outer walk carries on from.
                    try array.borrowingForEach { _ throws(Stop) in }
                case .dictionary(let dictionary):
                    try dictionary.borrowingForEach { _, _ throws(Stop) in throw Stop() }
                default:
                    break
                }
            }
        }
        #expect(visited == ["array", "dictionary"])
    }

    // MARK: - Objects

    /// An object taken out of the call that borrowed it is claimed, and outlives the collection
    /// it was borrowed from.
    @Test
    func keepsAnObjectTheReaderClaims() throws {
        var kept: CFString?

        do {
            let view = try #require(
                arrayView(NSArray(array: [NSMutableString(string: "kept past the walk")]))
            )

            view.borrowingForEach { element in
                if case .string(let string) = element { kept = string.withObject { $0 } }
            }
        }

        #expect(kept as String? == "kept past the walk")
    }

    /// What the closure throws comes out of the call that handed it the object with its type,
    /// so a walk that throws one type of error is stopped from inside the call.
    @Test
    func stopsAWalkFromInsideTheCallThatHandsOverAnObject() throws {
        let view = try #require(arrayView(NSArray(array: ["one", "two"])))
        var visited = 0

        #expect(throws: Stop()) {
            try view.borrowingForEach { element throws(Stop) in
                guard case .string(let string) = element else { return }

                visited += 1

                try string.withObject { _ throws(Stop) in throw Stop() }
            }
        }
        #expect(visited == 1)
    }

    /// A closure that does not say what it throws has its error come out all the same.
    @Test
    func throwsWhatTheClosureThrows() throws {
        let view = try #require(arrayView(NSArray(array: ["one"])))
        var caught: (any Error)?

        view.borrowingForEach { element in
            guard case .string(let string) = element else { return }

            do {
                try string.withObject { _ in throw Stop() }
            } catch {
                caught = error
            }
        }

        #expect(caught as? Stop == Stop())
    }

    /// A borrowed number reads as one that is owned does, whichever case holds it.
    @Test
    func readsANumberThatIsBorrowed() throws {
        let view = try #require(
            arrayView(
                NSArray(array: [
                    NSNumber(value: 42),
                    NSNumber(value: -42),
                    NSNumber(value: Int64.max),
                    NSNumber(value: UInt64.max),
                    NSNumber(value: 2.0),
                    NSNumber(value: true),
                ])
            )
        )
        var numbers = [CoreFoundationValue.Number?]()

        view.borrowingForEach { element in
            if case .number(let number) = element {
                numbers.append(number.value)
            }
        }

        // The boolean is not a number, and is not among them.
        #expect(
            numbers == [
                .integer(42), .integer(-42), .integer(.max), .unsignedInteger(.max),
                .floatingPoint(2.0),
            ]
        )
    }

    /// `Number` still has the one initializer, so a reference to it that names neither a label
    /// nor an argument type stands for it alone, as one that spells the label does. A second
    /// initializer, under any label, would not fail this test; it would stop it building.
    @Test
    func leavesTheInitializerOfNumberUnambiguous() throws {
        let read = CoreFoundationValue.Number.init
        let readByLabel = CoreFoundationValue.Number.init(_:)

        guard case .number(let view) = CoreFoundationValue(unchecked: NSNumber(value: 7)) else {
            Issue.record("A number was read as something else")
            return
        }

        #expect(read(view) == .integer(7))
        #expect(readByLabel(view) == .integer(7))
    }

    // MARK: - Objects of unknown origin

    /// A collection read as one of unknown origin lends its elements as ones of unknown origin,
    /// however deep.
    @Test
    func borrowsTheElementsOfACollectionOfUnknownOrigin() {
        let object = NSArray(array: [NSString(string: "one"), NSDictionary(dictionary: ["key": 1])])

        guard case .array(let view)? = CoreFoundationValue(object) else {
            Issue.record("An array was read as something else")
            return
        }

        var names = [String]()

        view.borrowingForEach { element in
            names.append(element.caseName)

            if case .dictionary(let dictionary) = element {
                dictionary.borrowingForEach { key, value in
                    names.append(key.caseName)
                    names.append(value.caseName)
                }
            }
        }

        #expect(names == ["string", "dictionary", "string", "number"])
    }

#if os(macOS)
    /// A proxy inside a collection of unknown origin is handed over as an object of another
    /// type, without being sent a message. Anything short of that does not fail this test; it
    /// ends the process.
    ///
    /// macOS alone: `NSProtocolChecker` is the proxy Foundation has to hand, and only macOS has
    /// it.
    @Test
    func borrowsAProxyInsideACollectionWithoutSendingItAMessage() {
        let proxy = NSProtocolChecker(target: NSObject(), protocol: (any NSObjectProtocol).self)
        let nested: [Any] = [proxy]
        let keyed: [String: Any] = ["key": proxy]
        let elements: [Any] = [
            NSString(string: "one"),
            proxy,
            NSArray(array: nested),
            NSDictionary(dictionary: keyed),
        ]

        guard case .array(let view)? = CoreFoundationValue(NSArray(array: elements)) else {
            Issue.record("An array was read as something else")
            return
        }

        var names = [String]()
        var isTheProxy = false

        view.borrowingForEach { element in
            names.append(element.caseName)

            switch element {
            case .other(let other):
                isTheProxy = other.withObject { $0 === proxy }
            case .array(let array):
                array.borrowingForEach { names.append($0.caseName) }
            case .dictionary(let dictionary):
                dictionary.borrowingForEach { _, value in names.append(value.caseName) }
            default:
                break
            }
        }

        #expect(names == ["string", "other", "array", "other", "dictionary", "other"])
        #expect(isTheProxy)
    }
#endif
}

extension CoreFoundationValue.Borrowed {
    /// The name of the case, for a test to compare.
    fileprivate var caseName: String {
        switch self {
        case .string: "string"
        case .boolean: "boolean"
        case .number: "number"
        case .data: "data"
        case .date: "date"
        case .array: "array"
        case .dictionary: "dictionary"
        case .other: "other"
        }
    }
}

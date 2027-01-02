//
//  CoreFoundationValue+BorrowedDictionaryView.swift
//  CoreFoundationKit
//
//  Copyright (c) 2026 Kang Jaehong
//  SPDX-License-Identifier: Apache-2.0
//

public import CoreFoundation
public import Foundation

extension CoreFoundationValue.Borrowed {
    /// A `CFDictionary` that is itself an element of a collection, borrowed as its keys and
    /// values are.
    ///
    /// What ``CoreFoundationValue/DictionaryView`` says of walking a dictionary holds here: each
    /// key and value is told apart as it is reached, the way the dictionary was, in an order
    /// that is no order to depend on, and the dictionary must not be mutated while it is walked.
    public struct DictionaryView: ~Escapable {
        /// The dictionary this is a view of.
        public let base: Object<CFDictionary>

        /// Whether the keys and values are of unknown origin, as the dictionary was.
        @usableFromInline
        let checksElements: Bool

        /// Creates a view of a borrowed dictionary.
        ///
        /// - Parameters:
        ///   - base: The dictionary.
        ///   - checksElements: Whether the keys and values are of unknown origin.
        @inlinable
        @_lifetime(copy base)
        init(base: Object<CFDictionary>, checksElements: Bool) {
            self.base = base
            self.checksElements = checksElements
        }

        /// The number of key-value pairs in the dictionary.
        @inlinable
        public var count: Int {
            // Asked of the Foundation type, as the count of a dictionary that is owned is.
            base.withObject { ($0 as NSDictionary).count }
        }

        /// Calls a closure with each key of the dictionary and its value, borrowed from the
        /// dictionary.
        ///
        /// The walk ends where `body` throws, which is how a reader stops one early.
        ///
        /// - Parameter body: A closure that takes a key and its value.
        /// - Throws: What `body` throws.
        @inline(always)
        public func borrowingForEach<Failure>(
            _ body: (
                _ key: borrowing CoreFoundationValue.Borrowed,
                _ value: borrowing CoreFoundationValue.Borrowed
            ) throws(Failure) -> Void
        ) throws(Failure) where Failure: Error {
            // Inlined always, which `@inline(__always)` does not promise: the optimizer holds
            // to that only while the caller or the walk is small, and this walk is called from
            // inside a reader's own closure, itself inlined into the walk outside it, which is
            // where the caller is largest. Left out of line there, it reaches `body` through a
            // thunk for every pair. Under Swift 6.4 a reader making a value of its own out of
            // an array of sixteen dictionaries measured as an eighth more work by borrowing
            // than through the sequences, and as over a sixth less once this was inlined.
            //
            // An array's walk is small enough that `@inline(__always)` holds for it wherever it
            // was measured, and it is left at that. Inlined always it made the reader it was
            // inlined into larger for nothing: swift-property-list walked a stored array of a
            // hundred numbers in a tenth more work.
            //
            // What lends the dictionary rethrows without a type, so the error is carried out of
            // it and thrown again as what it is.
            var failure: Failure?

            unsafe base.unmanaged._withUnsafeGuaranteedRef { dictionary in
                do throws(Failure) {
                    try CoreFoundationValue.Borrowed.forEach(
                        in: dictionary,
                        checked: checksElements,
                        body
                    )
                } catch {
                    failure = error
                }
            }

            if let failure { throw failure }
        }
    }
}

extension CoreFoundationValue.Borrowed {
    /// Calls a closure with each key of a dictionary and its value, borrowed from the
    /// dictionary.
    ///
    /// The keys and values are read out in one call, into room that is taken for the walk and
    /// given back when it ends: on the stack for a dictionary small enough, so that walking one
    /// allocates nothing.
    ///
    /// - Parameters:
    ///   - dictionary: The dictionary to walk.
    ///   - checked: Whether the keys and values are of unknown origin.
    ///   - body: A closure that takes a key and its value.
    /// - Throws: What `body` throws.
    @inlinable
    @inline(__always)
    static func forEach<Failure>(
        in dictionary: CFDictionary,
        checked: Bool,
        _ body: (
            _ key: borrowing CoreFoundationValue.Borrowed,
            _ value: borrowing CoreFoundationValue.Borrowed
        ) throws(Failure) -> Void
    ) throws(Failure) where Failure: Error {
        let count = (dictionary as NSDictionary).count

        guard count > 0 else { return }

#if compiler(>=6.4)
        try withUnsafeTemporaryAllocation(
            of: UnsafeRawPointer?.self,
            capacity: count * 2
        ) { storage throws(Failure) in
            try unsafe forEach(
                in: dictionary,
                count: count,
                readInto: storage,
                checked: checked,
                body
            )
        }
#else
        // Before Swift 6.4 `withUnsafeTemporaryAllocation` is not marked safe to call.
        try unsafe withUnsafeTemporaryAllocation(
            of: UnsafeRawPointer?.self,
            capacity: count * 2
        ) { storage throws(Failure) in
            try unsafe forEach(
                in: dictionary,
                count: count,
                readInto: storage,
                checked: checked,
                body
            )
        }
#endif
    }

    /// Reads the keys and values of a dictionary out into `storage`, and calls a closure with
    /// each key and its value.
    ///
    /// Unsafe to call with room for fewer than `count` keys and as many values.
    ///
    /// - Parameters:
    ///   - dictionary: The dictionary to walk.
    ///   - count: The number of key-value pairs in the dictionary, which is more than none.
    ///   - storage: Room for `count` keys, then `count` values.
    ///   - checked: Whether the keys and values are of unknown origin.
    ///   - body: A closure that takes a key and its value.
    /// - Throws: What `body` throws.
    @inlinable
    @inline(__always)
    static func forEach<Failure>(
        in dictionary: CFDictionary,
        count: Int,
        readInto storage: UnsafeMutableBufferPointer<UnsafeRawPointer?>,
        checked: Bool,
        _ body: (
            _ key: borrowing CoreFoundationValue.Borrowed,
            _ value: borrowing CoreFoundationValue.Borrowed
        ) throws(Failure) -> Void
    ) throws(Failure) where Failure: Error {
        // Not `nil`: the storage has room for at least one pair.
        let keys = storage.baseAddress!
        let values = unsafe keys + count

        unsafe CFDictionaryGetKeysAndValues(dictionary, keys, values)

        for position in 0..<count {
            // Neither is `nil`: a dictionary of objects holds no null key or value, and the
            // storage was filled with `count` of each.
            let key = unsafe Unmanaged<AnyObject>.fromOpaque(keys[position]!)
            let value = unsafe Unmanaged<AnyObject>.fromOpaque(values[position]!)

            // Each is made whole before the call, where an element of an array is made in the
            // branch that hands it over; the initializer says why.
            try body(
                unsafe CoreFoundationValue.Borrowed(
                    key,
                    checked: checked,
                    borrowedFrom: dictionary
                ),
                unsafe CoreFoundationValue.Borrowed(
                    value,
                    checked: checked,
                    borrowedFrom: dictionary
                )
            )
        }
    }
}

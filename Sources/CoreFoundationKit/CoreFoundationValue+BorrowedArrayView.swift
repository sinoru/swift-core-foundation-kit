//
//  CoreFoundationValue+BorrowedArrayView.swift
//  CoreFoundationKit
//
//  Copyright (c) 2026 Kang Jaehong
//  SPDX-License-Identifier: Apache-2.0
//

public import CoreFoundation
public import Foundation

extension CoreFoundationValue.Borrowed {
    /// A `CFArray` that is itself an element of a collection, borrowed as its elements are.
    ///
    /// What ``CoreFoundationValue/ArrayView`` says of walking an array holds here: each element
    /// is told apart as it is reached, the way the array was, and the array must not be mutated
    /// while it is walked.
    public struct ArrayView: ~Escapable {
        /// The array this is a view of.
        public let base: Object<CFArray>

        /// Whether the elements are of unknown origin, as the array was.
        @usableFromInline
        let checksElements: Bool

        /// Creates a view of a borrowed array.
        ///
        /// - Parameters:
        ///   - base: The array.
        ///   - checksElements: Whether the elements are of unknown origin.
        @inlinable
        @_lifetime(copy base)
        init(base: Object<CFArray>, checksElements: Bool) {
            self.base = base
            self.checksElements = checksElements
        }

        /// The number of elements in the array.
        @inlinable
        public var count: Int {
            // Asked of the Foundation type, as the count of an array that is owned is.
            base.withObject { ($0 as NSArray).count }
        }

        /// Calls a closure with each element of the array in order, borrowed from the array.
        ///
        /// The walk ends where `body` throws, which is how a reader stops one early.
        ///
        /// - Parameter body: A closure that takes an element.
        /// - Throws: What `body` throws.
        @inlinable
        @inline(__always)
        public func borrowingForEach<Failure>(
            _ body: (_ element: borrowing CoreFoundationValue.Borrowed) throws(Failure) -> Void
        ) throws(Failure) where Failure: Error {
            // Not `@inline(always)`, as a dictionary's walk is:
            // `Borrowed.DictionaryView.borrowingForEach(_:)` says why.
            //
            // What lends the array rethrows without a type, so the error is carried out of it
            // and thrown again as what it is.
            var failure: Failure?

            unsafe base.unmanaged._withUnsafeGuaranteedRef { array in
                do throws(Failure) {
                    try CoreFoundationValue.Borrowed.forEach(
                        in: array,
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
    /// Calls a closure with each element of an array in order, borrowed from the array.
    ///
    /// Marked to be inlined into whoever walks, along with what it calls. This package's own
    /// benchmarks read the same without that. A reader in another module that walks collections
    /// inside collections did not: the closure was reached through two thunks for every element,
    /// which for an array of booleans measured as a sixth more work.
    ///
    /// - Parameters:
    ///   - array: The array to walk.
    ///   - checked: Whether the elements are of unknown origin.
    ///   - body: A closure that takes an element.
    /// - Throws: What `body` throws.
    @inlinable
    @inline(__always)
    static func forEach<Failure>(
        in array: CFArray,
        checked: Bool,
        _ body: (_ element: borrowing CoreFoundationValue.Borrowed) throws(Failure) -> Void
    ) throws(Failure) where Failure: Error {
        // The count is read once, as an iterator reads it.
        let count = (array as NSArray).count

        for position in 0..<count {
            // Asked of the CoreFoundation type, which hands back the element as the array holds
            // it; `object(at:)` hands back one the caller has to claim.
            let element = unsafe Unmanaged<AnyObject>
                .fromOpaque(CFArrayGetValueAtIndex(array, position))

            try unsafe withElement(element, checked: checked, of: array, body)
        }
    }
}

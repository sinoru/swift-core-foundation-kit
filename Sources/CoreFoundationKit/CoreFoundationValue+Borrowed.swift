//
//  CoreFoundationValue+Borrowed.swift
//  CoreFoundationKit
//
//  Copyright (c) 2026 Kang Jaehong
//  SPDX-License-Identifier: Apache-2.0
//

public import CoreFoundation

extension CoreFoundationValue {
    /// An element of a collection, told apart by its CoreFoundation type ID and borrowed from
    /// the collection rather than claimed from it.
    ///
    /// A ``CoreFoundationValue`` owns the object it was made from, so making one for an element
    /// claims the element and letting go of it releases it again. A reader that turns each
    /// element into a value of its own has no use for either: for strings too long for a tagged
    /// pointer, the pair measured as an eighth of bridging an array of them. This is the same
    /// answer without the claim. The collection keeps its elements alive for as long as it is
    /// not mutated, which a walk already asks, and a value of this type cannot outlive the walk
    /// it was handed to: the compiler refuses to let one, or anything it carries, be returned,
    /// stored, or captured by a closure that escapes.
    ///
    /// The cases are those of ``CoreFoundationValue``. An object is carried as an ``Object``,
    /// which hands it over for the length of a call, and a collection as a view that borrows its
    /// own elements in turn — ``ArrayView`` and ``DictionaryView``.
    ///
    /// One is handed over by ``CoreFoundationValue/ArrayView/borrowingForEach(_:)`` and
    /// ``CoreFoundationValue/DictionaryView/borrowingForEach(_:)``, and by the same methods of
    /// the views here.
    public enum Borrowed: ~Escapable {
        /// A `CFString`.
        case string(Object<CFString>)
        /// A `CFBoolean`, which is one of two objects, as the value it stands for.
        case boolean(Bool)
        /// A `CFNumber`, of whichever numeric type it holds, whose ``Object/value`` reads it.
        case number(Object<CFNumber>)
        /// A `CFData`.
        case data(Object<CFData>)
        /// A `CFDate`.
        case date(Object<CFDate>)
        /// A `CFArray`, whose elements are borrowed in turn.
        case array(Borrowed.ArrayView)
        /// A `CFDictionary`, whose keys and values are borrowed in turn.
        case dictionary(Borrowed.DictionaryView)
        /// An object of any other type, CoreFoundation's or not.
        ///
        /// An element of a collection of unknown origin that cannot be asked for its type ID — a
        /// proxy — is one of these too, as it is for ``CoreFoundationValue/other(_:)``.
        case other(Object<CFTypeRef>)
    }
}

extension CoreFoundationValue.Borrowed {
    /// An object a collection holds, borrowed for as long as the collection is.
    ///
    /// The object is not claimed to make this, and is not this value's to hand out: it is
    /// reached through ``withObject(_:)``, and a reader that wants to keep it claims it there, as
    /// assigning any reference does.
    @safe
    public struct Object<Instance>: ~Escapable where Instance: AnyObject {
        /// The object, unclaimed. What this depends on keeps it alive.
        @usableFromInline
        let unmanaged: Unmanaged<Instance>

        /// Creates a borrow of an object that `owner` keeps alive.
        ///
        /// Unsafe to call for an object `owner` does not hold: the dependence on `owner` is the
        /// whole of what keeps the object from being used after it is gone.
        ///
        /// - Parameters:
        ///   - unmanaged: The object, unclaimed.
        ///   - owner: The collection that holds the object. This cannot outlive the borrow of
        ///     it.
        @inlinable
        @_lifetime(borrow owner)
        init(_ unmanaged: Unmanaged<Instance>, borrowedFrom owner: borrowing AnyObject) {
            unsafe self.unmanaged = unmanaged
        }

        /// Calls a closure with the object.
        ///
        /// The object is handed over as the collection holds it, without being claimed for the
        /// call. Bridging it — `$0 as String` — or asking it a question costs nothing more than
        /// that. Keeping it past the call claims it, which is safe and is the reader's to pay
        /// for.
        ///
        /// What `body` throws is thrown from here as the type it was thrown as, so a walk whose
        /// closure throws one type of error can be stopped from inside the call. What this is
        /// built on rethrows without a type — `Unmanaged` has no way to lend a reference that
        /// carries one — so the error is given its type back where it is caught, which a call
        /// that does not throw pays nothing for: bridging an array of strings, or of dates,
        /// measured the same either way. A call that does throw pays for a box: the error is
        /// put in one on its way out and taken out of it again, and one thrown by a closure
        /// that does not say what it throws is put in two. Carrying the result out as an
        /// optional instead was tried, and for a reader bridging an array of dates measured as
        /// a seventh more work: `Date` is laid out at run time, and so is an optional of one.
        ///
        /// - Parameter body: A closure that takes the object.
        /// - Returns: What `body` returns.
        /// - Throws: What `body` throws.
        @inlinable
        @inline(__always)
        public func withObject<Result, Failure>(
            _ body: (_ object: Instance) throws(Failure) -> Result
        ) throws(Failure) -> Result where Failure: Error {
            // What this depends on keeps the object alive for at least the length of the call,
            // which is the guarantee `_withUnsafeGuaranteedRef` asks its caller for. It is not a
            // public API, and is the one thing here to replace should the standard library take
            // it away.
            do {
                return try unsafe unmanaged._withUnsafeGuaranteedRef(body)
            } catch {
                // Only `body` throws, and it throws a `Failure`: what lends the object rethrows
                // without a type, so the error is given its type back where it is caught.
                throw error as! Failure
            }
        }
    }
}

extension CoreFoundationValue.Borrowed {
    /// Calls a closure with what an element of a collection is, borrowed from the collection.
    ///
    /// Each case is made in the branch that hands it over, rather than made by
    /// ``init(_:checked:borrowedFrom:)`` and handed over once. This is what an array's walk
    /// goes through: made the other way, an array of booleans read by a reader in another
    /// module measured as a tenth more work. A dictionary's walk does not, for the reason the
    /// initializer gives.
    ///
    /// Unsafe to call for an element `owner` does not hold.
    ///
    /// - Parameters:
    ///   - element: The element, unclaimed.
    ///   - checked: Whether the element is of unknown origin, and is asked for its type ID
    ///     under the guard ``CoreFoundationValue/typeID(of:)`` describes.
    ///   - owner: The collection that holds the element.
    ///   - body: A closure that takes the element.
    /// - Returns: What `body` returns.
    @inlinable
    @inline(__always)
    static func withElement<Result, Failure>(
        _ element: Unmanaged<AnyObject>,
        checked: Bool,
        of owner: AnyObject,
        _ body: (_ element: borrowing CoreFoundationValue.Borrowed) throws(Failure) -> Result
    ) throws(Failure) -> Result where Failure: Error {
        let typeID = unsafe element._withUnsafeGuaranteedRef {
            checked ? CoreFoundationValue.typeID(of: $0) : CFGetTypeID($0)
        }

        // One that cannot be asked is carried as an object of another type, as an element of a
        // sequence is: there is no `nil` to hand over for one element.
        guard let typeID else {
            return try body(.other(unsafe Object(element, borrowedFrom: owner)))
        }

        // The type ID just asked for is the check, as it is for a value that owns its object.
        let pointer = unsafe element.toOpaque()

        switch typeID {
        case CFStringGetTypeID():
            return try body(.string(unsafe Object(.fromOpaque(pointer), borrowedFrom: owner)))
        case CFBooleanGetTypeID():
            return try body(
                .boolean(unsafe element._withUnsafeGuaranteedRef { $0 === kCFBooleanTrue })
            )
        case CFNumberGetTypeID():
            return try body(.number(unsafe Object(.fromOpaque(pointer), borrowedFrom: owner)))
        case CFDataGetTypeID():
            return try body(.data(unsafe Object(.fromOpaque(pointer), borrowedFrom: owner)))
        case CFDateGetTypeID():
            return try body(.date(unsafe Object(.fromOpaque(pointer), borrowedFrom: owner)))
        case CFArrayGetTypeID():
            return try body(
                .array(
                    ArrayView(
                        base: unsafe Object(.fromOpaque(pointer), borrowedFrom: owner),
                        checksElements: checked
                    )
                )
            )
        case CFDictionaryGetTypeID():
            return try body(
                .dictionary(
                    DictionaryView(
                        base: unsafe Object(.fromOpaque(pointer), borrowedFrom: owner),
                        checksElements: checked
                    )
                )
            )
        default:
            return try body(.other(unsafe Object(element, borrowedFrom: owner)))
        }
    }
}

extension CoreFoundationValue.Borrowed {
    /// Creates what an element of a collection is, borrowed from the collection.
    ///
    /// The branches join here, which a value that owns nothing is free to do, and this is what
    /// a dictionary's walk makes a key and its value with. Telling both apart a branch at a
    /// time, as ``withElement(_:checked:of:_:)`` does for one, writes what tells the value apart
    /// out again for every case a key can be: a walk that hands each pair to a reader measured
    /// as 663 instructions that way and 193 this way, and no slower for it.
    ///
    /// Unsafe to call for an element `owner` does not hold.
    ///
    /// - Parameters:
    ///   - element: The element, unclaimed.
    ///   - checked: Whether the element is of unknown origin, and is asked for its type ID
    ///     under the guard ``CoreFoundationValue/typeID(of:)`` describes.
    ///   - owner: The collection that holds the element. This cannot outlive the borrow of it.
    @inlinable
    @inline(__always)
    @_lifetime(borrow owner)
    init(_ element: Unmanaged<AnyObject>, checked: Bool, borrowedFrom owner: borrowing AnyObject) {
        let typeID = unsafe element._withUnsafeGuaranteedRef {
            checked ? CoreFoundationValue.typeID(of: $0) : CFGetTypeID($0)
        }

        // One that cannot be asked is carried as an object of another type, as it is where a
        // closure is called with it.
        guard let typeID else {
            self = .other(unsafe Object(element, borrowedFrom: owner))
            return
        }

        let pointer = unsafe element.toOpaque()

        switch typeID {
        case CFStringGetTypeID():
            self = .string(unsafe Object(.fromOpaque(pointer), borrowedFrom: owner))
        case CFBooleanGetTypeID():
            self = .boolean(unsafe element._withUnsafeGuaranteedRef { $0 === kCFBooleanTrue })
        case CFNumberGetTypeID():
            self = .number(unsafe Object(.fromOpaque(pointer), borrowedFrom: owner))
        case CFDataGetTypeID():
            self = .data(unsafe Object(.fromOpaque(pointer), borrowedFrom: owner))
        case CFDateGetTypeID():
            self = .date(unsafe Object(.fromOpaque(pointer), borrowedFrom: owner))
        case CFArrayGetTypeID():
            self = .array(
                ArrayView(
                    base: unsafe Object(.fromOpaque(pointer), borrowedFrom: owner),
                    checksElements: checked
                )
            )
        case CFDictionaryGetTypeID():
            self = .dictionary(
                DictionaryView(
                    base: unsafe Object(.fromOpaque(pointer), borrowedFrom: owner),
                    checksElements: checked
                )
            )
        default:
            self = .other(unsafe Object(element, borrowedFrom: owner))
        }
    }
}

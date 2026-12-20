//
//  PyAsyncProtocol.swift
//  PySwiftKit
//
@preconcurrency import CPython

/// The `tp_as_async` slots of a `@PyClass(bases: [.async])` type: what lets
/// Python use its objects with `await` and with `async for`.
///
/// A class writes the methods it supports and leaves the others to their
/// defaults. Like every other slot, they are called with the GIL held and
/// return a new reference, or `nil` with a Python error set.
///
/// None of them is `async` itself: Python asks for an object to iterate and
/// drives that. `PySwiftCoroutine` (in `PySwiftConcurrency`) makes such an
/// object out of a Swift `async` closure:
///
/// ```swift
/// func __await__(__self__: PyPointer) -> PyPointer? {
///     PySwiftCoroutine.new(name: "Download") { try await self.task.value }
/// }
///
/// func __anext__() -> PyPointer? {
///     PySwiftCoroutine.next(name: "Ticker") { await self.ticks.next() }
/// }
/// ```
public protocol PyAsyncProtocol {
    /// `await object` (`am_await`).
    ///
    /// Returns the iterator that `await` drives: every value it yields goes
    /// to the event loop, and the value it ends with is what `await` gives.
    /// It may not be a native Python coroutine.
    func __await__(__self__: PyPointer) -> PyPointer?

    /// The start of `async for … in object` (`am_aiter`).
    ///
    /// Returns the asynchronous iterator, which is usually the object itself.
    func __aiter__(__self__: PyPointer) -> PyPointer?

    /// One step of `async for` (`am_anext`).
    ///
    /// Returns an awaitable for the next item. The awaitable raises
    /// `StopAsyncIteration` when there are no more items.
    func __anext__() -> PyPointer?
}

public extension PyAsyncProtocol {

    /// Not awaitable: raises what Python raises for a type without `__await__`.
    func __await__(__self__: PyPointer) -> PyPointer? {
        PyErr_SetString(PyExc_TypeError, "object \(Self.self) can't be used in 'await' expression")
        return nil
    }

    /// The object is its own asynchronous iterator.
    func __aiter__(__self__: PyPointer) -> PyPointer? {
        Py_NewRef(__self__)
    }

    /// Not an asynchronous iterator: raises what Python raises for a type without `__anext__`.
    func __anext__() -> PyPointer? {
        PyErr_SetString(PyExc_TypeError, "'async for' requires an iterator with __anext__ method, got \(Self.self)")
        return nil
    }
}

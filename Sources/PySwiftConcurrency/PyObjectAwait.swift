//
//  PyObjectAwait.swift
//  PySwiftKit
//
@preconcurrency import CPython
import PySwiftKit
import PySerializing

/// Awaits a Python awaitable from Swift.
///
/// ```swift
/// @PyMethod
/// func refresh(_ fetch: PyPointer) async throws -> PyPointer {
///     try await PyObject_Await(fetch)
/// }
/// ```
///
/// The awaitable runs on a Python event loop, as a task of its own, while the
/// Swift task is suspended. What it raises is thrown as a `PyRaisedException`.
/// If the Swift task is cancelled, the Python task is cancelled too and
/// `CancellationError` is thrown.
///
/// Call it without the GIL held.
///
/// - Parameters:
///   - awaitable: A coroutine, a future, or any object with `__await__`. Borrowed.
///   - loop: The event loop to run it on. Left out, it is the loop that awaits
///     the `async` `@PyMethod` or `@PyFunction` this is called from.
/// - Returns: What the awaitable gave. A new reference.
public func PyObject_Await(
    _ awaitable: PyPointer,
    loop: PyPointer? = nil,
    isolation: isolated (any Actor)? = #isolation
) async throws -> PyPointer {
    try Task.checkCancellation()
    let awaiter = try PyAwaiter.start(awaitable, on: loop)
    let value = await withTaskCancellationHandler {
        await withCheckedContinuation(isolation: isolation) { continuation in
            awaiter.wait(continuation)
        }
    } onCancel: {
        awaiter.cancel()
    }
    guard value.isError else { return value.object }

    let gil = PyGILState_Ensure()
    defer { PyGILState_Release(gil) }
    if Task.isCancelled {
        Py_DecRef(value.object)
        throw CancellationError()
    }
    throw PyRaisedException(value.object)
}

/// Awaits a Python awaitable from Swift, and converts what it gives.
///
/// ```swift
/// let rows = try await PyObject_Await(fetch, as: [String].self)
/// ```
///
/// See `PyObject_Await(_:loop:isolation:)`.
public func PyObject_Await<T: PyDeserialize>(
    _ awaitable: PyPointer,
    as type: T.Type,
    loop: PyPointer? = nil,
    isolation: isolated (any Actor)? = #isolation
) async throws -> T {
    let object = try await PyObject_Await(awaitable, loop: loop, isolation: isolation)
    let gil = PyGILState_Ensure()
    defer {
        Py_DecRef(object)
        PyGILState_Release(gil)
    }
    return try T.casted(from: object)
}

/// Awaits a Python awaitable from Swift for what it does; what it gives is dropped.
///
/// See `PyObject_Await(_:loop:isolation:)`.
public func PyObject_Await(
    _ awaitable: PyPointer,
    as type: Void.Type,
    loop: PyPointer? = nil,
    isolation: isolated (any Actor)? = #isolation
) async throws {
    let object = try await PyObject_Await(awaitable, loop: loop, isolation: isolation)
    let gil = PyGILState_Ensure()
    Py_DecRef(object)
    PyGILState_Release(gil)
}

/// Why `PyObject_Await` could not start.
public enum PyAwaitError: PyException, CustomStringConvertible {
    /// No loop was given, and the Swift task does not run for a Python coroutine.
    case noEventLoop

    public var description: String {
        switch self {
        case .noEventLoop:
            "PyObject_Await needs an event loop: call it from an async @PyMethod or @PyFunction that Python awaits, or pass the loop"
        }
    }

    public func pyException() -> PyPointer { PyExc_RuntimeError }
}

/// One `await` of a Python awaitable.
///
/// The GIL is its lock: Python's loop reports the result with the GIL held,
/// and the Swift task takes the GIL to ask for it.
private final class PyAwaiter: @unchecked Sendable {

    /// The `concurrent.futures.Future` of the Python task. Owned, until the result is in.
    private var future: PyPointer?
    private var continuation: CheckedContinuation<PySwiftCoroutine.Value, Never>?
    /// The result, if it came in before the Swift task asked for it.
    private var outcome: PySwiftCoroutine.Value?

    private init(future: PyPointer) {
        self.future = future
    }

    /// Schedules `awaitable` on the loop. Takes the GIL itself.
    static func start(_ awaitable: PyPointer, on loop: PyPointer?) throws -> PyAwaiter {
        let gil = PyGILState_Ensure()
        defer { PyGILState_Release(gil) }

        guard let asyncio = PyAsyncio.get() else { throw raised() }
        guard let loop = loop ?? PySwiftCoroutine.current?.loop else { throw PyAwaitError.noEventLoop }
        // The coroutine that was awaited can be closed, and let go of its
        // loop, while the calls below run.
        Py_IncRef(loop)
        defer { Py_DecRef(loop) }

        guard let coroutine = PyObject_CallOneArg(asyncio.awaitFunction, awaitable) else { throw raised() }
        defer { Py_DecRef(coroutine) }
        guard let future = asyncio.call(asyncio.runCoroutineThreadsafe, coroutine, loop) else {
            let error = raised()
            // It will not run. Closed, Python does not warn that it was never awaited.
            asyncio.callMethod(coroutine, asyncio.close)
            throw error
        }

        // The future refers to the awaiter through its callback, and the
        // awaiter to the future until the result is in.
        let awaiter = PyAwaiter(future: future)
        let retained = Unmanaged.passRetained(awaiter)
        guard let capsule = PyCapsule_New(retained.toOpaque(), nil, releaseAwaiter) else {
            retained.release()
            awaiter.abandon(asyncio)
            throw raised()
        }
        defer { Py_DecRef(capsule) }
        guard let callback = PyCFunction_NewEx(awaitDoneMethod, capsule, nil) else {
            let error = raised()
            awaiter.abandon(asyncio)
            throw error
        }
        defer { Py_DecRef(callback) }
        guard let added = PyObject_CallMethodOneArg(future, asyncio.addDoneCallback, callback) else {
            let error = raised()
            awaiter.abandon(asyncio)
            throw error
        }
        Py_DecRef(added)
        return awaiter
    }

    /// The Python task is done. Called by its future, with the GIL held.
    func resolve(_ value: PySwiftCoroutine.Value) {
        if let future { Py_DecRef(future) }
        future = nil
        if let continuation {
            self.continuation = nil
            continuation.resume(returning: value)
        } else {
            outcome = value
        }
    }

    /// The Swift task suspends until the result is in. Takes the GIL itself.
    func wait(_ continuation: CheckedContinuation<PySwiftCoroutine.Value, Never>) {
        let gil = PyGILState_Ensure()
        defer { PyGILState_Release(gil) }
        if let outcome {
            self.outcome = nil
            continuation.resume(returning: outcome)
        } else {
            self.continuation = continuation
        }
    }

    /// The Swift task was cancelled: so is the Python task. Takes the GIL itself.
    func cancel() {
        let gil = PyGILState_Ensure()
        defer { PyGILState_Release(gil) }
        guard let future, let asyncio = PyAsyncio.cached else { return }
        // Cancelling reports the result, which lets go of the future.
        Py_IncRef(future)
        asyncio.callMethod(future, asyncio.cancel)
        Py_DecRef(future)
    }

    /// Nothing will report a result: cancel the Python task and forget it.
    private func abandon(_ asyncio: PyAsyncio) {
        guard let future else { return }
        self.future = nil
        asyncio.callMethod(future, asyncio.cancel)
        Py_DecRef(future)
        if let outcome { Py_DecRef(outcome.object) }
        outcome = nil
    }

    /// The pending Python error, as a Swift error.
    private static func raised() -> any Error {
        if let exception = PyErr_GetRaisedException() {
            return PyRaisedException(exception)
        }
        return PyStandardException.runtimeError
    }
}

/// The future's done callback: `done(future)`, bound to a capsule that holds the awaiter.
private func awaitDone(_ capsule: PyPointer?, _ future: PyPointer?) -> PyPointer? {
    guard
        let future,
        let asyncio = PyAsyncio.cached,
        let pointer = PyCapsule_GetPointer(capsule, nil)
    else {
        PyErr_Clear()
        return .None
    }
    let awaiter = Unmanaged<PyAwaiter>.fromOpaque(pointer).takeUnretainedValue()
    // The exception is asked for, not raised by `result()`: raised here, its
    // traceback would hold on to the frames of the loop that is calling, and
    // through them to the exception itself.
    if let exception = PyObject_CallMethodNoArgs(future, asyncio.exception) {
        if exception != .None {
            awaiter.resolve(.init(object: exception, isError: true))
        } else if let result = PyObject_CallMethodNoArgs(future, asyncio.result) {
            awaiter.resolve(.init(object: result, isError: false))
        }
    }
    // Asking a cancelled future raises.
    if let raised = PyErr_GetRaisedException() {
        awaiter.resolve(.init(object: raised, isError: true))
    }
    return .None
}

private func releaseAwaiter(_ capsule: PyPointer?) {
    guard let pointer = PyCapsule_GetPointer(capsule, nil) else { return }
    Unmanaged<PyAwaiter>.fromOpaque(pointer).release()
}

nonisolated(unsafe) private let awaitDoneMethod: UnsafeMutablePointer<PyMethodDef> = {
    let method = UnsafeMutablePointer<PyMethodDef>.allocate(capacity: 1)
    method.initialize(to: PyMethodDef(ml_name: cString("done"), ml_meth: awaitDone, ml_flags: METH_O, ml_doc: nil))
    return method
}()

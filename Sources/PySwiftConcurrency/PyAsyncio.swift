//
//  PyAsyncio.swift
//  PySwiftKit
//
@preconcurrency import CPython
import PySwiftKit

/// The pieces of asyncio the coroutines use, looked up once.
///
/// Everything here is used with the GIL held, and lives as long as the
/// interpreter does.
struct PyAsyncio {

    /// `asyncio.get_running_loop`
    let getRunningLoop: PyPointer
    /// `asyncio.CancelledError`
    let cancelledError: PyPointer
    /// `asyncio.run_coroutine_threadsafe`
    let runCoroutineThreadsafe: PyPointer
    /// A function that finishes a loop future, unless it is finished already.
    let wakeFunction: PyPointer
    /// `async def swift_await(awaitable): return await awaitable`: a coroutine
    /// for any awaitable, which is what `run_coroutine_threadsafe` takes.
    let awaitFunction: PyPointer

    // Interned names of the methods and attributes that are looked up on every await.
    let createFuture: PyPointer
    let callSoonThreadsafe: PyPointer
    let futureBlocking: PyPointer
    let done: PyPointer
    let setResult: PyPointer
    let result: PyPointer
    let exception: PyPointer
    let cancel: PyPointer
    let close: PyPointer
    let addDoneCallback: PyPointer

    nonisolated(unsafe) private(set) static var cached: PyAsyncio?

    /// The cached pieces, importing asyncio the first time.
    /// `nil` with a Python error set if that fails.
    static func get() -> PyAsyncio? {
        if let cached { return cached }
        guard let module = PyImport_ImportModule("asyncio") else { return nil }
        defer { Py_DecRef(module) }
        guard
            let getRunningLoop = PyObject_GetAttrString(module, "get_running_loop"),
            let cancelledError = PyObject_GetAttrString(module, "CancelledError"),
            let runCoroutineThreadsafe = PyObject_GetAttrString(module, "run_coroutine_threadsafe"),
            let wakeFunction = PyCFunction_NewEx(wakeMethod, nil, nil),
            let awaitFunction = makeAwaitFunction(),
            let createFuture = PyUnicode_InternFromString("create_future"),
            let callSoonThreadsafe = PyUnicode_InternFromString("call_soon_threadsafe"),
            let futureBlocking = PyUnicode_InternFromString("_asyncio_future_blocking"),
            let done = PyUnicode_InternFromString("done"),
            let setResult = PyUnicode_InternFromString("set_result"),
            let result = PyUnicode_InternFromString("result"),
            let exception = PyUnicode_InternFromString("exception"),
            let cancel = PyUnicode_InternFromString("cancel"),
            let close = PyUnicode_InternFromString("close"),
            let addDoneCallback = PyUnicode_InternFromString("add_done_callback")
        else { return nil }
        let asyncio = PyAsyncio(
            getRunningLoop: getRunningLoop,
            cancelledError: cancelledError,
            runCoroutineThreadsafe: runCoroutineThreadsafe,
            wakeFunction: wakeFunction,
            awaitFunction: awaitFunction,
            createFuture: createFuture,
            callSoonThreadsafe: callSoonThreadsafe,
            futureBlocking: futureBlocking,
            done: done,
            setResult: setResult,
            result: result,
            exception: exception,
            cancel: cancel,
            close: close,
            addDoneCallback: addDoneCallback
        )
        cached = asyncio
        return asyncio
    }

    /// Finishes `future` from whatever thread this is, so that the task
    /// waiting on it runs again: `loop.call_soon_threadsafe(wake, future)`.
    ///
    /// A loop that was closed in the meantime has nobody left to wake.
    func wake(_ future: PyPointer, on loop: PyPointer) {
        callMethod(loop, callSoonThreadsafe, wakeFunction, future)
    }

    /// `function(first, second)`. A new reference, or `nil` with a Python error set.
    func call(_ function: PyPointer, _ first: PyPointer, _ second: PyPointer) -> PyPointer? {
        withUnsafeTemporaryAllocation(of: PyPointer?.self, capacity: 2) { args in
            args[0] = first
            args[1] = second
            return PyObject_Vectorcall(function, args.baseAddress, 2, nil)
        }
    }

    /// `object.name()`, for calls whose result and failure are both of no use.
    func callMethod(_ object: PyPointer, _ name: PyPointer) {
        if let returned = PyObject_CallMethodNoArgs(object, name) {
            Py_DecRef(returned)
        } else {
            PyErr_Clear()
        }
    }

    /// `object.name(first, second)`, for calls whose result and failure are both of no use.
    func callMethod(_ object: PyPointer, _ name: PyPointer, _ first: PyPointer, _ second: PyPointer) {
        withUnsafeTemporaryAllocation(of: PyPointer?.self, capacity: 3) { args in
            args[0] = object
            args[1] = first
            args[2] = second
            if let returned = PyObject_VectorcallMethod(name, args.baseAddress, 3, nil) {
                Py_DecRef(returned)
            } else {
                PyErr_Clear()
            }
        }
    }
}

/// `swift_await`, defined in Python: awaiting is something only Python code can do.
private func makeAwaitFunction() -> PyPointer? {
    guard let globals = PyDict_New() else { return nil }
    defer { Py_DecRef(globals) }
    PyDict_SetItemString(globals, "__builtins__", PyEval_GetBuiltins())
    guard
        let name = PyUnicode_FromString("pyswiftkit"),
        PyDict_SetItemString(globals, "__name__", name) == 0
    else { return nil }
    Py_DecRef(name)
    let source = """
    async def swift_await(awaitable):
        return await awaitable

    """
    guard let defined = PyRun_String(source, Py_file_input, globals, globals) else { return nil }
    Py_DecRef(defined)
    guard let function = PyDict_GetItemString(globals, "swift_await") else { return nil }
    return Py_NewRef(function)
}

/// `wake(future)`: `future.set_result(None)` unless the future is done.
///
/// It can be done already when the task waiting on it was cancelled in the
/// same turn of the loop; `set_result` would raise then.
private func wakeFuture(_: PyPointer?, _ future: PyPointer?) -> PyPointer? {
    guard let future, let asyncio = PyAsyncio.cached else { return .None }
    guard let done = PyObject_CallMethodNoArgs(future, asyncio.done) else { return nil }
    let isDone = PyObject_IsTrue(done) == 1
    Py_DecRef(done)
    if isDone { return .None }
    return PyObject_CallMethodOneArg(future, asyncio.setResult, .None)
}

nonisolated(unsafe) private let wakeMethod: UnsafeMutablePointer<PyMethodDef> = {
    let method = UnsafeMutablePointer<PyMethodDef>.allocate(capacity: 1)
    method.initialize(to: PyMethodDef(ml_name: cString("wake"), ml_meth: wakeFuture, ml_flags: METH_O, ml_doc: nil))
    return method
}()

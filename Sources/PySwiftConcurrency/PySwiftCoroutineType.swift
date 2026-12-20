//
//  PySwiftCoroutineType.swift
//  PySwiftKit
//
@preconcurrency import CPython
import PySwiftKit

extension PySwiftCoroutine {

    /// The Python type of the coroutine objects, `pyswiftkit.SwiftCoroutine`.
    ///
    /// It has `__await__`, `send`, `throw` and `close`, which is what makes
    /// an object a coroutine for `asyncio` and `collections.abc.Coroutine`.
    /// Touch it with the GIL held.
    nonisolated(unsafe) public static let PyType: PyTypePointer = {
        let asyncMethods = UnsafeMutablePointer<PyAsyncMethods>.allocate(capacity: 1)
        asyncMethods.initialize(to: PyAsyncMethods(
            am_await: coroutineSelf,
            am_aiter: nil,
            am_anext: nil,
            am_send: coroutineAmSend
        ))

        let methods = UnsafeMutablePointer<PyMethodDef>.allocate(capacity: 4)
        methods.initialize(to: .moduleOneArg(
            name: "send",
            doc: "send(value) -> run the coroutine one step: returns what it yields, or raises StopIteration with its result.",
            ml_meth: coroutineSend
        ))
        (methods + 1).initialize(to: .moduleWithArgs(
            name: "throw",
            doc: "throw(type[, value[, traceback]]) -> cancel the Swift task and raise the exception.",
            ml_meth: coroutineThrow
        ))
        (methods + 2).initialize(to: .moduleNoArgs(
            name: "close",
            doc: "close() -> cancel the Swift task.",
            ml_meth: coroutineClose
        ))
        (methods + 3).initialize(to: PyMethodDef())

        let properties = UnsafeMutablePointer<PyGetSetDef>.allocate(capacity: 4)
        properties.initialize(to: PyGetSetDef(name: cString("__name__"), get: coroutineName, set: nil, doc: nil, closure: nil))
        (properties + 1).initialize(to: PyGetSetDef(name: cString("__qualname__"), get: coroutineQualifiedName, set: nil, doc: nil, closure: nil))
        (properties + 2).initialize(to: PyGetSetDef(name: cString("cr_running"), get: coroutineIsRunning, set: nil, doc: nil, closure: nil))
        (properties + 3).initialize(to: PyGetSetDef())

        let type = PyTypePointer.allocate(capacity: 1)
        type.initialize(to: PyTypeObject())
        type.pointee.tp_name = cString("pyswiftkit.SwiftCoroutine")
        type.pointee.tp_doc = cString("A coroutine whose body is a Swift async function.")
        type.pointee.tp_basicsize = MemoryLayout<PySwiftObject>.stride
        type.pointee.tp_flags = NewPyObjectTypeFlag.DEFAULT | disallowInstantiation
        type.pointee.tp_dealloc = coroutineDealloc
        type.pointee.tp_repr = coroutineRepr
        type.pointee.tp_as_async = asyncMethods
        type.pointee.tp_iter = coroutineSelf
        type.pointee.tp_iternext = coroutineNext
        type.pointee.tp_methods = methods
        type.pointee.tp_getset = properties
        if PyType_Ready(type) < 0 {
            PyErr_Print()
            fatalError("PySwiftCoroutine: PyType_Ready failed")
        }
        return type
    }()
}

/// `Py_TPFLAGS_DISALLOW_INSTANTIATION`: a coroutine is made by calling the
/// Swift function, never by calling the type.
private let disallowInstantiation: UInt = 1 << 7

private func state(_ object: PyPointer?) -> PySwiftCoroutineState {
    Unmanaged.fromOpaque(PyObject_AS_SwiftPtr(object)).takeUnretainedValue()
}

// MARK: await

/// `__await__` and `__iter__`: the coroutine is the iterator that `await` drives.
private func coroutineSelf(_ object: PyPointer?) -> PyPointer? {
    Py_NewRef(object)
}

/// `am_send`: one step, with the result handed back directly.
private func coroutineAmSend(_ object: PyPointer?, _: PyPointer?, _ result: UnsafeMutablePointer<PyPointer?>?) -> PySendResult {
    var value: PyPointer?
    let status = state(object).step(&value)
    result?.pointee = value
    return status
}

/// `__next__`: one step. The result travels in a `StopIteration`.
private func coroutineNext(_ object: PyPointer?) -> PyPointer? {
    var value: PyPointer?
    switch state(object).step(&value) {
    case PYGEN_NEXT:
        return value
    case PYGEN_RETURN:
        if let value {
            raiseStopIteration(value)
            Py_DecRef(value)
        }
        return nil
    default:
        return nil
    }
}

/// `send(value)`: one step. There is nothing a sent value could be given to.
private func coroutineSend(_ object: PyPointer?, _: PyPointer?) -> PyPointer? {
    coroutineNext(object)
}

/// Raises `StopIteration(value)`.
///
/// The instance is made here: handed a bare value, Python would unpack a
/// tuple into the exception's arguments.
private func raiseStopIteration(_ value: PyPointer) {
    guard let exception = PyObject_CallOneArg(PyExc_StopIteration, value) else { return }
    PyErr_SetObject(PyExc_StopIteration, exception)
    Py_DecRef(exception)
}

// MARK: cancel

/// `throw(type[, value[, traceback]])`: what an event loop calls to cancel.
private func coroutineThrow(_ object: PyPointer?, _ args: UnsafePointer<PyPointer?>?, _ count: Py_ssize_t) -> PyPointer? {
    guard let args, (1...3).contains(count), let type = args[0] else {
        PyErr_SetString(PyExc_TypeError, "throw() takes 1 to 3 arguments (\(count) given)")
        return nil
    }
    state(object).close()

    let value = count > 1 ? args[1] : nil
    let traceback = count > 2 ? args[2] : nil
    if PyObject_IsInstance(type, PyExc_BaseException) == 1 {
        PyErr_SetRaisedException(Py_NewRef(type))
    } else if PyObject_IsSubclass(type, PyExc_BaseException) == 1 {
        if let value, value != .None {
            PyErr_SetObject(type, value)
        } else {
            PyErr_SetNone(type)
        }
    } else {
        PyErr_Clear()
        PyErr_SetString(PyExc_TypeError, "exceptions must be classes or instances deriving from BaseException, not \(pyTypeName(type))")
        return nil
    }
    if let traceback, traceback != .None, let exception = PyErr_GetRaisedException() {
        PyException_SetTraceback(exception, traceback)
        PyErr_SetRaisedException(exception)
    }
    return nil
}

/// `close()`.
private func coroutineClose(_ object: PyPointer?, _: PyPointer?) -> PyPointer? {
    state(object).close()
    return .None
}

// MARK: lifetime

private func coroutineDealloc(_ object: PyPointer?) {
    let state = Unmanaged<PySwiftCoroutineState>.fromOpaque(PyObject_AS_SwiftPtr(object))
    let coroutine = state.takeUnretainedValue()
    if coroutine.phase == .created {
        warnNeverAwaited(coroutine.name)
    }
    coroutine.close()
    state.release()
    PySwiftObject_Free(PySwiftObject_Cast(object))
}

/// `RuntimeWarning: coroutine '…' was never awaited`, as for a Python
/// coroutine: the Swift function it stands for did not run at all.
private func warnNeverAwaited(_ name: String) {
    // A dealloc can run while an exception is travelling; it has to stay untouched.
    let pending = PyErr_GetRaisedException()
    if PyErr_WarnEx(PyExc_RuntimeWarning, "coroutine '\(name)' was never awaited", 1) < 0 {
        PyErr_WriteUnraisable(nil)
    }
    if let pending { PyErr_SetRaisedException(pending) }
}

// MARK: description

private func coroutineRepr(_ object: PyPointer?) -> PyPointer? {
    let address = String(UInt(bitPattern: object), radix: 16)
    return PyUnicode_FromString("<SwiftCoroutine \(state(object).name) at 0x\(address)>")
}

/// `__qualname__`: the name the coroutine was made with, e.g. `Downloader.fetch`.
private func coroutineQualifiedName(_ object: PyPointer?, _: UnsafeMutableRawPointer?) -> PyPointer? {
    PyUnicode_FromString(state(object).name)
}

/// `__name__`: the last part of the qualified name.
private func coroutineName(_ object: PyPointer?, _: UnsafeMutableRawPointer?) -> PyPointer? {
    let name = state(object).name
    return PyUnicode_FromString(String(name[(name.lastIndex(of: ".").map(name.index(after:)) ?? name.startIndex)...]))
}

/// `cr_running`: whether the Swift task is running.
private func coroutineIsRunning(_ object: PyPointer?, _: UnsafeMutableRawPointer?) -> PyPointer? {
    state(object).phase == .running ? .True : .False
}

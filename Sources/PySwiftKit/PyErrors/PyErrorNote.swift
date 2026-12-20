//
//  PyErrorNote.swift
//  PySwiftKit
//
import Foundation
@preconcurrency import CPython

/// What is known about the failure behind a `PyStandardException` that is being thrown.
///
/// A `PyStandardException` is a bare case: it cannot say which value had the
/// wrong type, or which Python exception made a call fail. The code that throws
/// leaves that here, and `pyExceptionError()` uses it for the Python exception
/// it raises, so `except` gets a real message instead of a placeholder.
///
/// A note belongs to the next `PyStandardException` of the same case raised on
/// the same thread. Leaving one never sets Python's error indicator, so Swift
/// code is free to catch the error and carry on.
///
/// Nothing is done on the paths that succeed, so a note is not withdrawn when
/// Swift catches the error it was left for: it stays until the next error is
/// raised or noted. A bare case of the same kind thrown in between gets its text.
///
/// Only touched with the GIL held.
package enum PyErrorNote {

    enum Content {
        /// The text for the exception.
        case message(String)
        /// The text for a value of the wrong type: `TypeError` in Python,
        /// whichever case Swift throws for it.
        case wrongType(String)
        /// The Python exception that was pending. Owned.
        case exception(PyPointer)
    }

    nonisolated(unsafe) private static var kind: PyStandardException?
    nonisolated(unsafe) private static var content: Content?
    nonisolated(unsafe) private static var thread: UInt = 0

    private static func store(_ kind: PyStandardException, _ content: Content) {
        clear()
        self.kind = kind
        self.content = content
        self.thread = PyThread_get_thread_ident()
    }

    /// `kind`, with `message` as the text of the Python exception it becomes.
    package static func noting(_ kind: PyStandardException, _ message: String) -> PyStandardException {
        store(kind, .message(message))
        return kind
    }

    /// `kind`, with `message` as the text of the `TypeError` it becomes in Python.
    package static func notingWrongType(_ kind: PyStandardException, _ message: String) -> PyStandardException {
        store(kind, .wrongType(message))
        return kind
    }

    /// `kind`, with the pending Python error taken off the error indicator and
    /// kept, so that it is the exception Python gets if `kind` is raised.
    ///
    /// - Parameter printing: also print the error to `stderr`, as `PyErr_Print()` does.
    package static func capturing(_ kind: PyStandardException, printing: Bool = true) -> PyStandardException {
        guard let exception = PyErr_GetRaisedException() else {
            clear()
            return kind
        }
        store(kind, .exception(exception))
        if printing {
            PyErr_SetRaisedException(Py_NewRef(exception))
            PyErr_Print()
        }
        return kind
    }

    /// Forgets the note, if there is one.
    package static func clear() {
        if case .exception(let exception) = content {
            Py_DecRef(exception)
        }
        kind = nil
        content = nil
    }

    /// The note left for `kind` on this thread, handing over the exception it
    /// may hold. Any note is gone afterwards.
    static func take(for kind: PyStandardException) -> Content? {
        guard let content, self.kind == kind, thread == PyThread_get_thread_ident() else {
            clear()
            return nil
        }
        self.kind = nil
        self.content = nil
        return content
    }
}

/// The name of `object`'s Python type, as Python prints it in its own messages.
package func pyTypeName(_ object: PyPointer) -> String {
    guard let name = Py_TYPE(object)?.pointee.tp_name else { return "object" }
    return String(cString: name)
}

/// The error for a Python value of the wrong type: says what was expected and
/// what arrived, e.g. `TypeError: expected int, got str`.
package func pyCastError(_ kind: PyStandardException = .typeError, expected: String, got object: PyPointer) -> PyStandardException {
    PyErrorNote.notingWrongType(kind, "expected \(expected), got \(pyTypeName(object))")
}

/// The text a Swift error gets as a Python exception.
///
/// Prefers what the error says about itself (`LocalizedError`, `NSError`,
/// `CustomStringConvertible`) and otherwise spells out the value, e.g.
/// `NetworkError.timeout(seconds: 30)`.
package func pyErrorMessage(for error: any Error) -> String {
    describe(error)
}

/// Generic, and asking the type itself: a value cast from `any Error` passes
/// as an `NSError`, and so as anything an `NSError` conforms to.
private func describe<E: Error>(_ error: E) -> String {
    if let localized = error as? any LocalizedError, let text = localized.errorDescription {
        if let reason = localized.failureReason {
            return "\(text) \(reason)"
        }
        return text
    }
    if E.self is NSError.Type {
        return error.localizedDescription
    }
    let value = String(describing: error)
    if E.self is any CustomStringConvertible.Type {
        return value
    }
    if Mirror(reflecting: error).displayStyle == .enum {
        return "\(E.self).\(value)"
    }
    return value
}

/// The Python exception class for Swift errors that are not a `PyException`.
nonisolated(unsafe) let swiftException: PyPointer = {
    // PyErr_NewException wants "module.Class"; without the module it returns NULL.
    if let type = PyErr_NewException("pyswiftkit.SwiftError", nil, nil) {
        return type
    }
    PyErr_Clear()
    return PyExc_RuntimeError
}()

//
//  PyException.swift
//  PySwiftKit
//
//  Created by CodeBuilder on 24/10/2025.
//
import CPython

public protocol PyException: Error {
    func pyException() -> PyPointer
}

public extension PyException {
    
    /// Raises this error in Python.
    ///
    /// The exception Python gets is, in order of preference:
    /// - the Python error that is already pending, untouched;
    /// - the Python exception that made a PySwiftKit call throw this error;
    /// - `pyException()` with the best message there is: the one left by the
    ///   code that threw, or else a description of this error.
    func pyExceptionError() {
        if PyErr_Occurred() != nil {
            PyErrorNote.clear()
            return
        }
        if let standard = self as? PyStandardException {
            switch PyErrorNote.take(for: standard) {
            case .exception(let exception):
                PyErr_SetRaisedException(exception)
                return
            case .message(let message):
                message.withCString { PyErr_SetString(pyException(), $0) }
                return
            case .wrongType(let message):
                message.withCString { PyErr_SetString(getPyException(type: .typeError), $0) }
                return
            case nil:
                break
            }
        } else {
            PyErrorNote.clear()
        }
        pyErrorMessage(for: self).withCString { PyErr_SetString(pyException(), $0) }
    }
    
    func raiseException(exc: PyPointer, _ message: String) {
        message.withCString { PyErr_SetString(exc, $0) }
    }
    
    func triggerError(_ msg: String) {
        msg.withCString { PyErr_SetString(pyException(), $0) }
    }
    
}

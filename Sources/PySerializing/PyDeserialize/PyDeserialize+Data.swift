//
//  PyDeserialize+Data.swift
//  PySwiftKit
//
import CPython
import PySwiftKit
import Foundation

extension Data: PyDeserialize {
    
    public static func casted(unsafe object: PyPointer) throws -> Data {
        switch object {
        case .PyMemoryView:
            let data_size = PyObject_Size(object)
            // The view's own buffer: borrowed from the memoryview, which releases it itself.
            let py_buf = PyMemoryView_GET_BUFFER(object)
            var indices = [0]
            // fetch RawPointer from PyBuffer, if fail return nil
            guard let buf_ptr = PyBuffer_GetPointer(py_buf, &indices) else { throw PyStandardException.memoryError }
            // cast RawPointer as UInt8 pointer
            let uint8_pointer = buf_ptr.assumingMemoryBound(to: UInt8.self)
            
            // finally create Data from the UInt8 pointer
            return Data(UnsafeMutableBufferPointer(start: uint8_pointer, count: data_size))
            
        case .PyBytes:
            return try Self.fromBytes(bytes: object)
        case .PyByteArray:
            return try Self.fromByteArray(bytes: object)
        default: throw pyCastError(expected: "bytes, bytearray or memoryview", got: object)
        }
    }
    
    public static func casted(from object: PyPointer) throws -> Data {
        switch object {
        case .PyMemoryView:
            let data_size = PyObject_Size(object)
            // The view's own buffer: borrowed from the memoryview, which releases it itself.
            let py_buf = PyMemoryView_GET_BUFFER(object)
            var indices = [0]
            // fetch RawPointer from PyBuffer, if fail return nil
            guard let buf_ptr = PyBuffer_GetPointer(py_buf, &indices) else { throw PyStandardException.memoryError }
            // cast RawPointer as UInt8 pointer
            let uint8_pointer = buf_ptr.assumingMemoryBound(to: UInt8.self)
            
            // finally create Data from the UInt8 pointer
            return Data(UnsafeMutableBufferPointer(start: uint8_pointer, count: data_size))
            
        case .PyBytes:
            return try Self.fromBytes(bytes: object)
        case .PyByteArray:
            return try Self.fromByteArray(bytes: object)
        default: throw pyCastError(expected: "bytes, bytearray or memoryview", got: object)
        }
    }
}


extension Data {
    @inlinable public static func fromBytes(bytes: PyPointer) throws -> Self {
        let data_size = PyBytes_Size(bytes)
        // PyBytes to MemoryView
        
        guard let mview = PyMemoryView_FromObject(bytes) else { throw PyStandardException.bufferError }
        defer { Py_DecRef(mview) }
        // fetch PyBuffer from MemoryView
        let py_buf = PyMemoryView_GET_BUFFER(mview)
        var indices = [0]
        // fetch RawPointer from PyBuffer, if fail return nil
        guard let buf_ptr = PyBuffer_GetPointer(py_buf, &indices) else { throw PyStandardException.bufferError }
        // cast RawPointer as UInt8 pointer
        let data = Self(
            bytes: buf_ptr,
            count: data_size
        )
        return data
    }
    
    @inlinable public static func fromByteArray(bytes: PyPointer) throws -> Self {
        
        let data_size = PyByteArray_Size(bytes)
        // PyBytes to MemoryView
        guard let mview = PyMemoryView_FromObject(bytes) else { throw PyStandardException.bufferError }
        defer { Py_DecRef(mview) }
        // fetch PyBuffer from MemoryView
        let py_buf = PyMemoryView_GET_BUFFER(mview)
        var indices = [0]
        // fetch RawPointer from PyBuffer, if fail return nil
        guard let buf_ptr = PyBuffer_GetPointer(py_buf, &indices) else { throw PyStandardException.bufferError }
        // cast RawPointer as UInt8 pointer
        let data = Self(
            bytes: buf_ptr,
            count: data_size
        )
        return data
    }
}

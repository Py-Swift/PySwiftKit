//
//  PySwiftCoroutine.swift
//  PySwiftKit
//
@preconcurrency import CPython
import PySwiftKit
import PySerializing

/// Python coroutine objects whose body is a Swift `async` closure.
///
/// This is what an `async` `@PyMethod` or `@PyFunction` returns to Python:
///
/// ```python
/// text = await downloader.fetch(url)
/// ```
///
/// The object is a coroutine for Python in every way that counts: it can be
/// awaited, passed to `asyncio.run()`, `create_task()`, `gather()` and
/// `wait_for()`, cancelled and closed. Like a Python coroutine it does nothing
/// until it is awaited. The Swift closure then runs in a `Task`, without the
/// GIL, and what it returns or throws is what `await` gives or raises.
///
/// It needs a running asyncio event loop.
public enum PySwiftCoroutine {

    /// Values on their way from Python's thread into the coroutine's closure.
    ///
    /// The wrapper converts the arguments on Python's thread and hands them
    /// to the task exactly once, so nothing is shared. Whether their types
    /// are `Sendable` is not something generated code can know.
    public struct Captured<Values>: @unchecked Sendable {
        public let value: Values

        @inlinable
        public init(_ value: Values) {
            self.value = value
        }
    }

    /// What a coroutine's closure ends with: the object `await` gives, or the
    /// exception it raises.
    ///
    /// Every `Value` has to be returned from the closure it was made in: it
    /// owns a reference that only the coroutine gives back.
    public struct Value: @unchecked Sendable {
        /// The result, or the exception instance. Owned.
        let object: PyPointer
        let isError: Bool

        init(object: PyPointer, isError: Bool) {
            self.object = object
            self.isError = isError
        }

        /// `await` gives `value`, converted to Python. Takes the GIL itself.
        public init<T: PySerialize>(_ value: T) {
            let gil = PyGILState_Ensure()
            object = value.pyPointer()
            isError = false
            PyGILState_Release(gil)
        }

        /// `await` gives `object`, whose reference is handed over, or `None`.
        public init(owned object: PyPointer?) {
            self.object = object ?? .None
            isError = false
        }

        /// `await` raises `error`, as a sync wrapper would raise it. Takes the GIL itself.
        ///
        /// Call it where the error was caught: the detail PySwiftKit keeps
        /// for a `PyStandardException` belongs to the thread that threw it.
        public init(raising error: any Error) {
            let gil = PyGILState_Ensure()
            object = pyException(for: error)
            isError = true
            PyGILState_Release(gil)
        }

        /// `await` gives `None`.
        public static var none: Value { .init(object: .None, isError: false) }
    }

    /// The coroutine whose closure the current task is running.
    @TaskLocal static var current: PySwiftCoroutineState?
}

extension PySwiftCoroutine {

    /// A new coroutine object for `body`. Call it with the GIL held.
    ///
    /// `body` starts on the first step of the `await`, in a new `Task`, and
    /// runs without the GIL. What it captured is destroyed with the GIL held.
    ///
    /// - Parameters:
    ///   - name: The coroutine's `__qualname__`, e.g. `"Downloader.fetch"`.
    ///   - objects: Python objects `body` uses. Borrowed here; the coroutine
    ///     keeps its own references until `body` is done.
    /// - Returns: A new reference, or `nil` with a Python error set.
    public static func new(
        name: String,
        keeping objects: [PyPointer] = [],
        _ body: @escaping @Sendable () async -> Value
    ) -> PyPointer? {
        let state = Unmanaged.passRetained(PySwiftCoroutineState(name: name, keeping: objects, body: body))
        guard let object = PySwiftObject_Create(PyType, state.toOpaque()) else {
            state.takeUnretainedValue().close()
            state.release()
            return nil
        }
        return object
    }

    /// A coroutine that gives Python what `body` returns, and raises what it throws.
    public static func new<T: PySerialize & SendableMetatype>(
        name: String = "swift_coroutine",
        _ body: @escaping @Sendable () async throws -> T
    ) -> PyPointer? {
        new(name: name) {
            do {
                return Value(try await body())
            } catch {
                return Value(raising: error)
            }
        }
    }

    /// A coroutine that gives Python the object `body` returns. Its reference
    /// is handed over, as with a `@PyMethod` that returns a `PyPointer`.
    public static func new(
        name: String = "swift_coroutine",
        _ body: @escaping @Sendable () async throws -> PyPointer
    ) -> PyPointer? {
        new(name: name) {
            do {
                return Value(owned: try await body())
            } catch {
                return Value(raising: error)
            }
        }
    }

    /// A coroutine that gives Python the object `body` returns (its reference
    /// is handed over), or `None`.
    public static func new(
        name: String = "swift_coroutine",
        _ body: @escaping @Sendable () async throws -> PyPointer?
    ) -> PyPointer? {
        new(name: name) {
            do {
                return Value(owned: try await body())
            } catch {
                return Value(raising: error)
            }
        }
    }

    /// A coroutine that gives Python `None` when `body` is done.
    public static func new(
        name: String = "swift_coroutine",
        _ body: @escaping @Sendable () async throws -> Void
    ) -> PyPointer? {
        new(name: name) {
            do {
                try await body()
                return .none
            } catch {
                return Value(raising: error)
            }
        }
    }

    /// A coroutine for `__anext__`: gives Python the item `body` returns, and
    /// ends the `async for` (`StopAsyncIteration`) when it returns `nil`.
    public static func next<T: PySerialize & SendableMetatype>(
        name: String = "swift_coroutine",
        _ body: @escaping @Sendable () async throws -> T?
    ) -> PyPointer? {
        new(name: name) {
            do {
                guard let item = try await body() else {
                    return Value(raising: PyStandardException.stopAsyncIteration)
                }
                return Value(item)
            } catch {
                return Value(raising: error)
            }
        }
    }
}

/// The Python exception instance for a Swift error. A new reference. GIL held.
func pyException(for error: any Error) -> PyPointer {
    if let raised = error as? PyRaisedException {
        return Py_NewRef(raised.exception)
    }
    if error is CancellationError, let cancelled = PyAsyncio.cached?.cancelledError {
        if let instance = PyObject_CallNoArgs(cancelled) {
            return instance
        }
        PyErr_Clear()
    }
    // From here on exactly what a sync wrapper's catch clauses do.
    if let error = error as? any PyException {
        error.pyExceptionError()
    } else {
        error.anyErrorException()
    }
    if let exception = PyErr_GetRaisedException() {
        return exception
    }
    return PyObject_CallNoArgs(PyExc_RuntimeError)
}

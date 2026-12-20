//
//  PySwiftCoroutineState.swift
//  PySwiftKit
//
@preconcurrency import CPython
import PySwiftKit

/// The Swift side of one coroutine object.
///
/// The GIL is its lock: every property is read and written with the GIL held,
/// by Python's thread in the type's slots and by the Swift task only in the
/// last thing it does. The one exception is `body`, see `start()`.
final class PySwiftCoroutineState: @unchecked Sendable {

    enum Phase {
        /// Made, never awaited. Nothing runs.
        case created
        /// The Swift task runs and Python waits on `waiter`.
        case running
        /// The Swift task is done and `outcome` waits to be collected.
        case finished
        /// Collected, cancelled or closed.
        case closed
    }

    let name: String
    private(set) var phase = Phase.created

    /// The closure to run. Kept until the task is done, so that everything it
    /// captured is destroyed with the GIL held.
    private var body: (@Sendable () async -> PySwiftCoroutine.Value)?
    private var task: Task<Void, Never>?

    /// The event loop the coroutine is awaited on. Owned, while running.
    private(set) var loop: PyPointer?
    /// The loop future that Python's task waits on. Owned, while running.
    private var waiter: PyPointer?
    /// What the Swift closure ended with. Its object is owned, while finished.
    private var outcome: PySwiftCoroutine.Value?
    /// Python objects the Swift closure uses. Owned, until it is done.
    private var kept: [PyPointer]

    init(name: String, keeping objects: [PyPointer], body: @escaping @Sendable () async -> PySwiftCoroutine.Value) {
        self.name = name
        self.body = body
        self.kept = objects
        for object in objects { Py_IncRef(object) }
    }

    // MARK: Python's side

    /// One step of the `await`, as `am_send` reports it.
    func step(_ result: inout PyPointer?) -> PySendResult {
        switch phase {
        case .created:
            guard
                let asyncio = PyAsyncio.get(),
                let loop = PyObject_CallNoArgs(asyncio.getRunningLoop)
            else { return PYGEN_ERROR }
            guard let waiter = PyObject_CallMethodNoArgs(loop, asyncio.createFuture) else {
                Py_DecRef(loop)
                return PYGEN_ERROR
            }
            self.loop = loop
            self.waiter = waiter
            phase = .running
            start()
            return suspend(asyncio, &result)

        case .running:
            // Driven again although the Swift closure has not finished: wait some more.
            guard let asyncio = PyAsyncio.get(), let loop, let waiter else { return PYGEN_ERROR }
            guard let done = PyObject_CallMethodNoArgs(waiter, asyncio.done) else { return PYGEN_ERROR }
            let isDone = PyObject_IsTrue(done) == 1
            Py_DecRef(done)
            if isDone {
                // Somebody else finished the future; it cannot be waited on twice.
                guard let fresh = PyObject_CallMethodNoArgs(loop, asyncio.createFuture) else { return PYGEN_ERROR }
                Py_DecRef(waiter)
                self.waiter = fresh
            }
            return suspend(asyncio, &result)

        case .finished:
            phase = .closed
            guard let outcome else { return PYGEN_ERROR }
            self.outcome = nil
            if outcome.isError {
                PyErr_SetRaisedException(outcome.object)
                return PYGEN_ERROR
            }
            result = outcome.object
            return PYGEN_RETURN

        case .closed:
            PyErr_SetString(PyExc_RuntimeError, "cannot reuse already awaited coroutine")
            return PYGEN_ERROR
        }
    }

    /// Hands `waiter` to the event loop: the task that drives the coroutine
    /// sleeps until the future is done.
    private func suspend(_ asyncio: PyAsyncio, _ result: inout PyPointer?) -> PySendResult {
        guard let waiter, PyObject_SetAttr(waiter, asyncio.futureBlocking, .True) == 0 else {
            return PYGEN_ERROR
        }
        result = Py_NewRef(waiter)
        return PYGEN_NEXT
    }

    /// Nobody waits for the result any more: a running Swift task is
    /// cancelled, and whatever it still returns is dropped.
    func close() {
        switch phase {
        case .created:
            body = nil
            releaseKept()
        case .running:
            // `body` and `kept` are the running closure's; `finish` lets go of them.
            task?.cancel()
        case .finished:
            if let outcome { Py_DecRef(outcome.object) }
            outcome = nil
        case .closed:
            return
        }
        phase = .closed
        releaseLoop()
    }

    // MARK: Swift's side

    private func start() {
        task = Task {
            // `body` is not touched by anyone else between here and `finish`.
            let value = await PySwiftCoroutine.$current.withValue(self) {
                await self.body.unsafelyUnwrapped()
            }
            let gil = PyGILState_Ensure()
            self.finish(value)
            PyGILState_Release(gil)
        }
    }

    /// The Swift closure returned. Called by its task, with the GIL held.
    private func finish(_ value: PySwiftCoroutine.Value) {
        task = nil
        body = nil
        releaseKept()
        guard phase == .running else {
            Py_DecRef(value.object)
            return
        }
        outcome = value
        phase = .finished
        if let asyncio = PyAsyncio.cached, let loop, let waiter {
            asyncio.wake(waiter, on: loop)
        }
        // From here on the coroutine refers to nothing but its result, so it
        // is never part of a reference cycle that is left behind.
        releaseLoop()
    }

    private func releaseLoop() {
        if let loop { Py_DecRef(loop) }
        if let waiter { Py_DecRef(waiter) }
        loop = nil
        waiter = nil
    }

    private func releaseKept() {
        for object in kept { Py_DecRef(object) }
        kept = []
    }
}

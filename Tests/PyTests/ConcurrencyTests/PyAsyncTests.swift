//
//  PyAsyncTests.swift
//  PySwiftKit
//
//  `async` `@PyMethod`s and `@PyFunction`s awaited by Python, Python awaited
//  by Swift, and the `.async` base: driven from Python, on asyncio.
//

import XCTest
@preconcurrency import CPython
@testable import PySwiftKit
@testable import PySerializing
@testable import PySwiftWrapper

// MARK: - awaiting Swift

@MainActor
final class PyAsyncMethodTests: XCTestCase {

    func test_await_gives_what_the_swift_function_returns() throws {
        try initPy()
        runPython("""
        async def main():
            obj = AsyncTestClass("swift")
            assert await obj.greet("python") == "swift greets python"
            assert await obj.add(40, 2) == 42
            assert await obj.immediate() == 7
            assert await obj.nothing() is None
            assert await obj.optional_text(True) == "swift"
            assert await obj.optional_text(False) is None
            assert await obj.merge({"a": [1]}, {"a": [2], "b": []}) == {"a": [1, 2], "b": []}

            probe = Probe()
            assert await obj.echo(probe) is probe
            assert await obj.maybe(probe, True) is probe
            assert await obj.maybe(probe, False) is None
            # A tuple must arrive as the tuple, not unpacked into StopIteration's arguments.
            pair = (1, probe)
            assert await obj.echo(pair) is pair
            assert await obj.echo(()) == ()

            assert await AsyncTestClass.squares(5) == [0, 1, 4, 9, 16]
            assert await pyswiftwrapper.module_async_total({"a": [1, 2], "b": [3]}) == 6
            assert await pyswiftwrapper.module_async_echo(probe) is probe
            assert await pyswiftwrapper.module_async_ready() == "ready"

            # Not on Python's thread: Python goes on while Swift works.
            assert await obj.off_main_thread() is True

        asyncio.run(main())
        """)
    }

    func test_the_object_is_a_coroutine_for_python() throws {
        try initPy()
        runPython("""
        import collections.abc, inspect

        obj = AsyncTestClass("swift")
        coro = obj.greet("python")
        assert type(coro).__name__ == "SwiftCoroutine"
        assert isinstance(coro, collections.abc.Coroutine)
        assert isinstance(coro, collections.abc.Awaitable)
        assert asyncio.iscoroutine(coro)
        assert inspect.isawaitable(coro)
        assert coro.__name__ == "greet"
        assert coro.__qualname__ == "AsyncTestClass.greet"
        assert repr(coro).startswith("<SwiftCoroutine AsyncTestClass.greet at 0x"), repr(coro)
        assert coro.cr_running is False
        assert coro.__await__() is coro
        # asyncio.run() takes it as it takes a coroutine made by `async def`.
        assert asyncio.run(coro) == "swift greets python"
        assert coro.cr_running is False

        function = pyswiftwrapper.module_async_ready()
        assert function.__qualname__ == function.__name__ == "module_async_ready"
        assert asyncio.run(function) == "ready"

        static = AsyncTestClass.squares(2)
        assert static.__qualname__ == "AsyncTestClass.squares"
        assert asyncio.run(static) == [0, 1]

        try:
            type(coro)()
        except TypeError as error:
            assert "cannot create" in str(error), error
        else:
            assert False, "SwiftCoroutine() made an object"
        """)
    }

    func test_tasks_gather_and_timeouts_take_swift_coroutines() throws {
        try initPy()
        runPython("""
        async def main():
            obj = AsyncTestClass("swift")

            task = asyncio.create_task(obj.greet("task"))
            assert "AsyncTestClass.greet" in repr(task), repr(task)
            assert await task == "swift greets task"

            results = await asyncio.gather(*(obj.add(n, n) for n in range(200)))
            assert results == [n * 2 for n in range(200)]

            mixed = await asyncio.gather(obj.add(1, 1), obj.fail("no"), obj.greet("x"), return_exceptions=True)
            assert mixed[0] == 2 and mixed[2] == "swift greets x", mixed
            assert type(mixed[1]).__name__ == "SwiftError", mixed

            async with asyncio.TaskGroup() as group:
                first = group.create_task(obj.add(1, 2))
                second = group.create_task(pyswiftwrapper.module_async_total({"a": [4]}))
            assert (first.result(), second.result()) == (3, 4)

            async with asyncio.timeout(5):
                assert await obj.add(2, 2) == 4
            assert await asyncio.wait_for(obj.add(3, 3), 5) == 6
            assert await asyncio.shield(obj.add(4, 4)) == 8

            done, pending = await asyncio.wait([asyncio.ensure_future(obj.add(n, 1)) for n in range(10)])
            assert not pending and sorted(t.result() for t in done) == list(range(1, 11))

            # Python awaiting Swift awaiting nothing, from many Python coroutines at once.
            async def chain(n):
                return await obj.add(await obj.add(n, 1), 1)
            assert await asyncio.gather(*(chain(n) for n in range(50))) == [n + 2 for n in range(50)]

        asyncio.run(main())
        """)
    }

    func test_the_swift_function_starts_when_it_is_awaited() throws {
        try initPy()
        runPython("""
        async def main():
            obj = AsyncTestClass("swift")
            started = AsyncTestClass.started_count()
            coro = obj.sleep(0.0)
            await asyncio.sleep(0.02)
            assert AsyncTestClass.started_count() == started, "the Swift function ran before it was awaited"
            assert await coro == "slept"
            assert AsyncTestClass.started_count() == started + 1

        asyncio.run(main())
        """)
    }

    func test_swift_errors_are_raised_by_await() throws {
        try initPy()
        runPython("""
        async def main():
            obj = AsyncTestClass("swift")
            text = "the disk is full"
            await assert_raises_async("fail", "SwiftError", lambda: obj.fail(text), text)
            await assert_raises_async("fail_at_once", ValueError, lambda: obj.fail_at_once())
            await assert_raises_async("checked", OverflowError, lambda: obj.checked(-1))
            assert await obj.checked(3) == 3
            await assert_raises_async("localized", "SwiftError", lambda: obj.fail_localized(None), "the fixture could not finish its work")
            await assert_raises_async("module function", "SwiftError", lambda: pyswiftwrapper.module_async_fail(text), text)

            # The error belongs to the await: the coroutine object itself is made without one.
            coro = obj.fail(text)
            await assert_raises_async("fail, awaited later", "SwiftError", lambda: coro, text)

            # A task that fails keeps the exception for whoever asks.
            task = asyncio.create_task(obj.fail(text))
            await asyncio.wait([task])
            assert type(task.exception()).__name__ == "SwiftError" and text in str(task.exception())

            # What Python sent wrong is refused by the call, before there is anything to await.
            assert_raises("greet(int)", TypeError, lambda: obj.greet(5), "expected str, got int")
            assert_raises("add(1)", TypeError, lambda: obj.add(1), "add() takes 2 arguments (1 given)")
            assert_raises("merge", TypeError, lambda: obj.merge({}, {"a": ["b"]}))
            assert_raises("module total", TypeError, lambda: pyswiftwrapper.module_async_total(5))

        asyncio.run(main())
        """)
    }

    func test_a_coroutine_is_awaited_once() throws {
        try initPy()
        runPython("""
        async def main():
            obj = AsyncTestClass("swift")
            coro = obj.add(1, 2)
            assert await coro == 3
            await assert_raises_async("second await", RuntimeError, lambda: coro, "cannot reuse already awaited coroutine")

            closed = obj.add(1, 2)
            closed.close()
            closed.close()
            await assert_raises_async("await after close", RuntimeError, lambda: closed, "cannot reuse already awaited coroutine")

            failed = obj.fail("once")
            await assert_raises_async("first await", "SwiftError", lambda: failed, "once")
            await assert_raises_async("await after an error", RuntimeError, lambda: failed, "cannot reuse already awaited coroutine")

        asyncio.run(main())
        """)
    }

    func test_a_coroutine_that_is_never_awaited_warns_and_does_not_run() throws {
        try initPy()
        runPython("""
        import warnings

        obj = AsyncTestClass("swift")
        started = AsyncTestClass.started_count()
        with warnings.catch_warnings(record=True) as caught:
            warnings.simplefilter("always")
            obj.sleep(0.0)
            gc.collect()
        assert [str(w.message) for w in caught] == ["coroutine 'AsyncTestClass.sleep' was never awaited"], caught
        assert caught[0].category is RuntimeWarning
        assert AsyncTestClass.started_count() == started

        # Closed on purpose, there is nothing to warn about.
        with warnings.catch_warnings(record=True) as caught:
            warnings.simplefilter("always")
            obj.sleep(0.0).close()
            gc.collect()
        assert not caught, caught

        # As an error, the warning cannot be raised from a dealloc: it is reported and dropped.
        with warnings.catch_warnings():
            warnings.simplefilter("error")
            reported = []
            hook, sys.unraisablehook = sys.unraisablehook, reported.append
            try:
                obj.sleep(0.0)
                gc.collect()
            finally:
                sys.unraisablehook = hook
        assert len(reported) == 1 and reported[0].exc_type is RuntimeWarning, reported
        del reported
        """)
    }

    func test_send_throw_and_close_follow_the_coroutine_protocol() throws {
        try initPy()
        runPython("""
        import time

        obj = AsyncTestClass("swift")

        # Without a running event loop there is nothing to wait on.
        coro = obj.add(1, 2)
        assert_raises("send without a loop", RuntimeError, lambda: coro.send(None), "no running event loop")
        coro.close()

        thrown = KeyError("gone")
        coro = obj.add(1, 2)
        assert assert_raises("throw(instance)", KeyError, lambda: coro.throw(thrown)) is thrown
        assert_raises("throw(class)", ValueError, lambda: coro.throw(ValueError))
        assert_raises("throw(class, value)", ValueError, lambda: coro.throw(ValueError, "why"), "why")
        assert_raises("throw(1)", TypeError, lambda: coro.throw(1), "exceptions must be classes or instances")
        assert_raises("throw()", TypeError, lambda: coro.throw(), "throw() takes 1 to 3 arguments")
        assert_raises("send after throw", RuntimeError, lambda: coro.send(None), "cannot reuse already awaited coroutine")

        # Driven by hand: the first step starts Swift and yields the future to wait on.
        probe = Probe()
        async def first_step(coro):
            waiter = coro.send(None)
            assert asyncio.isfuture(waiter) and waiter._asyncio_future_blocking
            waiter._asyncio_future_blocking = False
            assert coro.cr_running is True
            # A second step while Swift works yields the same future again.
            assert coro.send(None) is waiter
            waiter._asyncio_future_blocking = False

        loop = asyncio.new_event_loop()
        coro = obj.sleep_holding(probe, 0.05)
        loop.run_until_complete(first_step(coro))
        loop.close()
        # Swift finishes with the loop gone: nobody is woken, and the result waits.
        deadline = time.monotonic() + 5
        while coro.cr_running and time.monotonic() < deadline:
            time.sleep(0.005)
        assert coro.cr_running is False
        try:
            coro.send(None)
        except StopIteration as stop:
            assert stop.value is probe
        else:
            assert False, "the finished coroutine did not return"
        assert_raises("send after the result", RuntimeError, lambda: coro.send(None), "cannot reuse already awaited coroutine")
        """)
    }

    func test_python_callables_are_called_from_the_swift_task() throws {
        try initPy()
        runPython("""
        async def main():
            obj = AsyncTestClass("swift")
            seen = []
            assert await obj.report(seen.append, 3) is None
            assert seen == ["swift 0", "swift 1", "swift 2"], seen

            probe = Probe()
            got = []
            await obj.report_object(got.append, probe)
            assert len(got) == 1 and got[0] is probe

            # A lambda nothing else refers to lives until Swift is done with it.
            total = [0]
            await obj.report(lambda text: total.__setitem__(0, total[0] + len(text)), 4)
            assert total[0] == 4 * len("swift 0")

        asyncio.run(main())
        """)
    }
}

// MARK: - cancellation

@MainActor
final class PyAsyncCancellationTests: XCTestCase {

    func test_a_timeout_cancels_the_swift_task() throws {
        try initPy()
        runPython("""
        async def main():
            obj = AsyncTestClass("swift")
            started, cancelled = AsyncTestClass.started_count(), AsyncTestClass.cancelled_count()
            await assert_raises_async("wait_for", TimeoutError, lambda: asyncio.wait_for(obj.sleep(30.0), 0.05))
            await settled("the Swift task noticing", lambda: AsyncTestClass.cancelled_count() == cancelled + 1)
            assert AsyncTestClass.started_count() == started + 1

            try:
                async with asyncio.timeout(0.05):
                    await obj.sleep(30.0)
            except TimeoutError:
                pass
            else:
                assert False, "the timeout did not end the await"
            await settled("the Swift task noticing", lambda: AsyncTestClass.cancelled_count() == cancelled + 2)

        asyncio.run(main())
        """)
    }

    func test_cancelling_a_task_cancels_the_swift_task() throws {
        try initPy()
        runPython("""
        async def main():
            obj = AsyncTestClass("swift")
            cancelled = AsyncTestClass.cancelled_count()

            # The task runs the Swift coroutine itself.
            task = asyncio.create_task(obj.sleep(30.0))
            await asyncio.sleep(0.02)
            assert not task.done()
            assert task.cancel()
            await assert_raises_async("cancelled task", asyncio.CancelledError, lambda: task)
            assert task.cancelled()
            await settled("the Swift task noticing", lambda: AsyncTestClass.cancelled_count() == cancelled + 1)

            # The task runs a Python coroutine that awaits the Swift one.
            async def outer():
                return await obj.sleep(30.0)
            task = asyncio.create_task(outer())
            await asyncio.sleep(0.02)
            task.cancel()
            await assert_raises_async("cancelled outer task", asyncio.CancelledError, lambda: task)
            await settled("the Swift task noticing", lambda: AsyncTestClass.cancelled_count() == cancelled + 2)

            # Python does not wait for Swift: a function that ignores the
            # cancellation still ends the await at once.
            async def patient():
                try:
                    return await obj.sleep(30.0)
                except asyncio.CancelledError:
                    return "recovered"
            task = asyncio.create_task(patient())
            await asyncio.sleep(0.02)
            task.cancel()
            assert await task == "recovered"
            await settled("the Swift task noticing", lambda: AsyncTestClass.cancelled_count() == cancelled + 3)

        asyncio.run(main())
        """)
    }

    func test_tasks_left_behind_are_cancelled_with_the_loop() throws {
        try initPy()
        runPython("""
        import time

        obj = AsyncTestClass("swift")
        cancelled = AsyncTestClass.cancelled_count()
        left = []

        async def main():
            left.append(asyncio.create_task(obj.sleep(30.0)))
            await asyncio.sleep(0.02)

        asyncio.run(main())           # shuts the loop down with the task still waiting
        assert left[0].cancelled()
        deadline = time.monotonic() + 5
        while AsyncTestClass.cancelled_count() != cancelled + 1 and time.monotonic() < deadline:
            time.sleep(0.005)
        assert AsyncTestClass.cancelled_count() == cancelled + 1, "the Swift task outlived its event loop"
        """)
    }

    func test_dropping_a_running_coroutine_cancels_the_swift_task() throws {
        try initPy()
        runPython("""
        import time

        obj = AsyncTestClass("swift")
        cancelled = AsyncTestClass.cancelled_count()

        async def first_step(coro):
            coro.send(None)._asyncio_future_blocking = False

        loop = asyncio.new_event_loop()
        coro = obj.sleep(30.0)
        loop.run_until_complete(first_step(coro))
        del coro                      # the last reference, with Swift still at work
        gc.collect()
        loop.close()
        deadline = time.monotonic() + 5
        while AsyncTestClass.cancelled_count() != cancelled + 1 and time.monotonic() < deadline:
            time.sleep(0.005)
        assert AsyncTestClass.cancelled_count() == cancelled + 1, "the Swift task outlived its coroutine"
        """)
    }
}

// MARK: - the main actor

@MainActor
final class PyAsyncMainActorTests: XCTestCase {

    // A main-actor function needs the main thread to run on, so Python's
    // event loop runs on a thread of its own here, as it does in an app.

    func test_main_actor_methods_run_on_the_main_actor() async throws {
        try initPy()
        runPython("""
        pyswiftmainactor.fixture = MainActorAsyncTestClass("main")
        """)
        await runPythonOffMain("""
        obj = pyswiftmainactor.fixture

        async def main():
            assert await obj.greet("python") == "main greets python"
            assert await obj.on_main_thread() is True
            assert await obj.off_main_thread() is True, "a nonisolated method ran on the main actor"
            probe = Probe()
            assert await obj.echo(probe) is probe
            assert await obj.merge({"a": [1]}, {"a": [2]}) == {"a": [1, 2]}
            await assert_raises_async("fail", "SwiftError", lambda: obj.fail("not today"), "not today")
            assert_raises("greet(int)", TypeError, lambda: obj.greet(5), "expected str, got int")

            assert await pyswiftmainactor.main_async_total({"a": [1, 2]}) == 3
            assert await pyswiftmainactor.main_async_on_main_thread() is True

            results = await asyncio.gather(*(obj.greet(str(n)) for n in range(50)))
            assert results == [f"main greets {n}" for n in range(50)]

            await assert_balanced_async("echo", lambda: obj.echo(probe), probe)

            # The main actor awaiting Python.
            async def answer():
                await asyncio.sleep(0.001)
                return probe
            assert await obj.relay(answer()) is probe
            await assert_balanced_async("relay", lambda: obj.relay(answer()), probe)

        asyncio.run(main())
        """)
        runPython("""
        assert pyswiftmainactor.fixture.call_count() == 51
        del pyswiftmainactor.fixture
        """)
    }
}

// MARK: - awaiting Python

@MainActor
final class PyObjectAwaitTests: XCTestCase {

    func test_swift_awaits_python_awaitables() throws {
        try initPy()
        runPython("""
        async def main():
            obj = AsyncTestClass("swift")
            loop = asyncio.get_running_loop()
            probe = Probe()

            async def answer(value=41, delay=0.001):
                await asyncio.sleep(delay)
                return value

            assert await obj.relay(answer()) == 41
            assert await obj.relay(answer(probe)) is probe
            assert await obj.relay_number(answer()) == 42
            assert await obj.relay_dropping(answer()) is None

            # Any awaitable, not only a coroutine.
            future = loop.create_future()
            loop.call_later(0.005, future.set_result, "late")
            assert await obj.relay(future) == "late"
            ready = loop.create_future()
            ready.set_result("ready")
            assert await obj.relay(ready) == "ready"
            assert await obj.relay(asyncio.create_task(answer(7))) == 7

            # A Swift coroutine, awaited by Swift.
            assert await obj.relay(obj.greet("again")) == "swift greets again"
            assert await obj.relay(obj.relay(obj.relay(answer(probe)))) is probe

            assert await obj.call_and_await(answer, probe) is probe
            assert await obj.total([answer(n) for n in range(10)]) == 45

            # Both sides at once.
            results = await asyncio.gather(*(obj.relay_number(answer(n)) for n in range(100)))
            assert results == [n + 1 for n in range(100)]

        asyncio.run(main())
        """)
    }

    func test_python_errors_travel_through_swift() throws {
        try initPy()
        runPython("""
        async def main():
            obj = AsyncTestClass("swift")
            raised = KeyError("lost")

            async def broken():
                await asyncio.sleep(0.001)
                raise raised

            # Python gets the very exception it raised.
            assert await assert_raises_async("relay", KeyError, lambda: obj.relay(broken()), "lost") is raised
            assert await assert_raises_async("twice", KeyError, lambda: obj.relay(obj.relay(broken()))) is raised

            await assert_raises_async("not awaitable", TypeError, lambda: obj.relay(5), "can't be used in 'await' expression")
            await assert_raises_async("wrong result", TypeError, lambda: obj.relay_number(asyncio.sleep(0, "text")), "expected int, got str")
            await assert_raises_async("call raises", ZeroDivisionError, lambda: obj.call_and_await(lambda x: 1 / 0, None))

            failed = asyncio.get_running_loop().create_future()
            failed.set_exception(raised)
            assert await assert_raises_async("failed future", KeyError, lambda: obj.relay(failed)) is raised

        asyncio.run(main())
        """)
    }

    func test_cancelling_reaches_the_python_coroutine_swift_awaits() throws {
        try initPy()
        runPython("""
        async def main():
            obj = AsyncTestClass("swift")
            reached = []

            async def slow():
                try:
                    await asyncio.sleep(30)
                except asyncio.CancelledError:
                    reached.append("cancelled")
                    raise

            task = asyncio.create_task(obj.relay(slow()))
            await asyncio.sleep(0.05)
            assert not task.done()
            task.cancel()
            await assert_raises_async("cancelled", asyncio.CancelledError, lambda: task)
            await settled("the Python coroutine that Swift awaited", lambda: reached == ["cancelled"])

            await assert_raises_async("timeout", TimeoutError, lambda: asyncio.wait_for(obj.relay(slow()), 0.05))
            await settled("the Python coroutine that Swift awaited", lambda: reached == ["cancelled"] * 2)

            # Cancelled from Python's side, the await in Swift throws what Python raised.
            inner = asyncio.create_task(slow())
            outer = asyncio.create_task(obj.relay(inner))
            await asyncio.sleep(0.05)
            inner.cancel()
            await assert_raises_async("inner cancelled", "CancelledError", lambda: outer)
            assert reached == ["cancelled"] * 3

        asyncio.run(main())
        """)
    }

    func test_awaiting_needs_an_event_loop() async throws {
        try initPy()
        // Not called from a coroutine Python awaits, and no loop passed.
        let object = withFixtureGIL { PyLong_FromLong(1)! }
        defer { withFixtureGIL { object.decRef() } }
        do {
            let result = try await PyObject_Await(object)
            withFixtureGIL { result.decRef() }
            XCTFail("awaited without an event loop")
        } catch let error as PyAwaitError {
            XCTAssertTrue(error.description.contains("needs an event loop"))
        }
        withFixtureGIL { XCTAssertNoPyError() }
    }

    func test_swift_awaits_python_on_a_loop_it_is_given() async throws {
        try initPy()
        // A loop running on a Python thread, and a Swift task that is not
        // awaited by anything in Python.
        let names = ["loop", "probe", "make", "stop"]
        runPython("""
        import threading

        loop = asyncio.new_event_loop()
        thread = threading.Thread(target=loop.run_forever)
        thread.start()
        probe = Probe()

        # The snippet's globals are gone by the time these run: what they
        # use is bound as defaults.
        async def make(value, sleep=asyncio.sleep):
            await sleep(0.001)
            return value

        def stop(loop=loop, thread=thread):
            loop.call_soon_threadsafe(loop.stop)
            thread.join()
            loop.close()

        pyswiftwrapper.await_fixture = (loop, probe, make, stop)
        """)
        let fixture = FixtureObjects(names)
        defer { fixture.release() }

        let coroutine = withFixtureGIL { PyObject_CallOneArg(fixture["make"], fixture["probe"])! }
        let result = try await PyObject_Await(coroutine, loop: fixture["loop"])
        XCTAssertEqual(result, fixture["probe"])

        let number = withFixtureGIL {
            let seven = PyLong_FromLong(7)!
            defer { seven.decRef() }
            return PyObject_CallOneArg(fixture["make"], seven)!
        }
        let seven = try await PyObject_Await(number, as: Int.self, loop: fixture["loop"])
        XCTAssertEqual(seven, 7)

        withFixtureGIL {
            XCTAssertNoPyError()
            result.decRef()
            coroutine.decRef()
            number.decRef()
            PyObject_CallNoArgs(fixture["stop"])?.decRef()
            XCTAssertNoPyError()
        }
        runPython("del pyswiftwrapper.await_fixture")
    }
}

/// The objects a Python snippet left in `pyswiftwrapper.await_fixture`, by name.
private struct FixtureObjects: @unchecked Sendable {
    private var objects: [String: PyPointer] = [:]

    @MainActor
    init(_ names: [String]) {
        withFixtureGIL {
            let module = PyImport_ImportModule("pyswiftwrapper")!
            defer { module.decRef() }
            let tuple = PyObject_GetAttrString(module, "await_fixture")!
            defer { tuple.decRef() }
            for (index, name) in names.enumerated() {
                objects[name] = Py_NewRef(PyTuple_GetItem(tuple, index))
            }
        }
    }

    subscript(name: String) -> PyPointer { objects[name]! }

    func release() {
        withFixtureGIL {
            for object in objects.values { object.decRef() }
        }
    }
}

// MARK: - the .async base

@MainActor
final class PyAsyncBaseTests: XCTestCase {

    func test_an_async_class_is_awaitable_and_an_async_iterator() throws {
        try initPy()
        runPython("""
        import collections.abc

        async def main():
            countdown = AsyncCountdownTestClass(3)
            assert isinstance(countdown, collections.abc.Awaitable)
            assert isinstance(countdown, collections.abc.AsyncIterator)
            assert await countdown == 3
            assert countdown.__aiter__() is countdown
            assert [number async for number in countdown] == [3, 2, 1]
            assert [number async for number in countdown] == []
            assert await countdown == 0

            seen = []
            async for number in AsyncCountdownTestClass(4):
                seen.append(number)
                if number == 2:
                    break
            assert seen == [4, 3, 2]

            assert await anext(AsyncCountdownTestClass(9)) == 9
            assert await anext(AsyncCountdownTestClass(0), "empty") == "empty"

        asyncio.run(main())
        """)
    }

    func test_what_the_protocol_leaves_out_raises_type_error() throws {
        try initPy()
        runPython("""
        async def main():
            plain = AsyncDefaultsTestClass()
            await assert_raises_async("await", TypeError, lambda: plain, "AsyncDefaultsTestClass can't be used in 'await' expression")
            assert plain.__aiter__() is plain

            async def loop_over():
                async for _ in plain:
                    pass
            await assert_raises_async("async for", TypeError, loop_over, "__anext__")

        asyncio.run(main())
        """)
    }
}

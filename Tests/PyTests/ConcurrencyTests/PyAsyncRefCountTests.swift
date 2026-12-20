//
//  PyAsyncRefCountTests.swift
//  PySwiftKit
//
//  Reference counting around `async` wrappers: what a coroutine keeps while
//  Swift works, and that all of it is given back however the await ends.
//

import XCTest
@preconcurrency import CPython
@testable import PySwiftKit
@testable import PySerializing
@testable import PySwiftWrapper

@MainActor
final class PyAsyncRefCountTests: XCTestCase {

    func test_arguments_and_results_are_balanced() throws {
        try initPy()
        runPython("""
        async def main():
            obj = AsyncTestClass("swift")
            probe = Probe()
            text = "text that is nobody else's " * 3
            table = {text: [1, 2, 3]}
            seen = lambda value: None

            await assert_balanced_async("echo", lambda: obj.echo(probe), probe, obj)
            await assert_balanced_async("maybe", lambda: obj.maybe(probe, True), probe)
            await assert_balanced_async("maybe not", lambda: obj.maybe(probe, False), probe)
            await assert_balanced_async("greet", lambda: obj.greet(text), text, obj)
            await assert_balanced_async("merge", lambda: obj.merge(table, table), table, text)
            await assert_balanced_async("nothing", lambda: obj.nothing(), obj)
            await assert_balanced_async("static", lambda: AsyncTestClass.squares(3), AsyncTestClass)
            await assert_balanced_async("module echo", lambda: pyswiftwrapper.module_async_echo(probe), probe)
            await assert_balanced_async("module total", lambda: pyswiftwrapper.module_async_total(table), table, text)
            await assert_balanced_async("closure", lambda: obj.report(seen, 2), seen, obj)
            await assert_balanced_async("closure with an object", lambda: obj.report_object(seen, probe), seen, probe)
            await assert_balanced_async("task", lambda: asyncio.create_task(obj.echo(probe)), probe)
            await assert_balanced_async("gather", lambda: asyncio.gather(obj.echo(probe), obj.maybe(probe, True)), probe)

        asyncio.run(main())
        """)
    }

    func test_awaiting_leaves_nothing_behind() throws {
        try initPy()
        runPython("""
        async def main():
            obj = AsyncTestClass("swift")
            probe = Probe()
            table = {"a": [1, 2, 3], "b": [4]}

            await assert_no_growth_async("add", lambda: obj.add(1, 2))
            await assert_no_growth_async("echo", lambda: obj.echo(probe))
            await assert_no_growth_async("merge", lambda: obj.merge(table, table))
            await assert_no_growth_async("module", lambda: pyswiftwrapper.module_async_total(table))
            await assert_no_growth_async("new instance", lambda: AsyncTestClass("temporary").greet("x"))

            async def failing():
                try:
                    await obj.fail_localized(probe)
                except Exception:
                    pass
            await assert_no_growth_async("error", failing)

        asyncio.run(main())
        """)
    }

    func test_errors_are_balanced() throws {
        try initPy()
        runPython("""
        async def main():
            obj = AsyncTestClass("swift")
            probe = Probe()
            text = "a reason that is nobody else's " * 3

            async def swallowed(make):
                try:
                    await make()
                except Exception:
                    pass

            await assert_balanced_async("fail", lambda: swallowed(lambda: obj.fail(text)), text, obj)
            await assert_balanced_async("fail with an object", lambda: swallowed(lambda: obj.fail_localized(probe)), probe)
            await assert_balanced_async("module fail", lambda: swallowed(lambda: pyswiftwrapper.module_async_fail(text)), text)

            # Refused by the call: the arguments that did convert are let go of.
            def refused():
                try:
                    obj.maybe(probe, probe)
                except TypeError:
                    pass
            assert_balanced("wrong argument", refused, probe, obj)

        asyncio.run(main())
        """)
    }

    func test_the_instance_lives_as_long_as_its_coroutine_needs_it() throws {
        try initPy()
        runPython("""
        import warnings

        async def main():
            live = AsyncTestClass.live_count()

            # Nothing in Python refers to the instance while Swift works on it.
            task = asyncio.create_task(AsyncTestClass("temporary").greet("python"))
            await asyncio.sleep(0)
            gc.collect()
            assert AsyncTestClass.live_count() == live + 1, "freed while its method was running"
            assert await task == "temporary greets python"
            assert AsyncTestClass.live_count() == live, "the coroutine kept the instance after the method returned"
            del task

            # A coroutine that is never awaited holds the instance until it is dropped.
            with warnings.catch_warnings():
                warnings.simplefilter("ignore")
                coro = AsyncTestClass("waiting").greet("nobody")
                assert AsyncTestClass.live_count() == live + 1
                del coro
            assert AsyncTestClass.live_count() == live

            closed = AsyncTestClass("closed").greet("nobody")
            closed.close()
            assert AsyncTestClass.live_count() == live, "close() did not let go of the instance"
            del closed

            # Cancelled: the instance goes when Swift has noticed.
            task = asyncio.create_task(AsyncTestClass("cancelled").sleep(30.0))
            await asyncio.sleep(0.02)
            task.cancel()
            try:
                await task
            except asyncio.CancelledError:
                pass
            del task
            await settled("the cancelled method's instance", lambda: AsyncTestClass.live_count() == live)

            many = [AsyncTestClass(str(n)) for n in range(100)]
            results = await asyncio.gather(*(one.greet("x") for one in many))
            assert results == [f"{n} greets x" for n in range(100)]
            del many
            assert AsyncTestClass.live_count() == live

        asyncio.run(main())
        assert AsyncTestClass.freed_without_gil() == 0, "a Swift instance was destroyed without the GIL"
        """)
    }

    func test_objects_swift_keeps_past_the_await() throws {
        try initPy()
        runPython("""
        async def main():
            obj = AsyncTestClass("swift")
            probe = Probe()
            gone = weakref.ref(probe)
            before = sys.getrefcount(probe)
            for _ in range(5):
                await obj.keep(probe)
            assert obj.kept_count() == 5
            assert sys.getrefcount(probe) == before + 5
            del probe
            assert gone() is not None
            obj.drop_all()
            assert gone() is None

            probe = Probe()
            gone = weakref.ref(probe)
            await obj.keep(probe)
            del probe, obj
            assert gone() is None, "what the instance kept outlived the instance"

        asyncio.run(main())
        """)
    }

    func test_coroutines_that_never_run_give_their_arguments_back() throws {
        try initPy()
        runPython("""
        import warnings

        obj = AsyncTestClass("swift")
        probe = Probe()
        seen = lambda value: None
        table = {"a": [1, 2, 3]}

        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            assert_balanced("dropped", lambda: obj.echo(probe), probe, obj)
            assert_balanced("dropped, two arguments", lambda: obj.maybe(probe, True), probe)
            assert_balanced("dropped closure", lambda: obj.report_object(seen, probe), seen, probe)
            assert_balanced("dropped module function", lambda: pyswiftwrapper.module_async_echo(probe), probe)
            assert_no_growth("dropped", lambda: obj.echo(probe))
            assert_no_growth("dropped, converted", lambda: obj.merge(table, table))

        assert_balanced("closed", lambda: obj.echo(probe).close(), probe, obj)
        assert_balanced("closed closure", lambda: obj.report_object(seen, probe).close(), seen, probe)
        assert_no_growth("closed", lambda: obj.echo(probe).close())

        def thrown_into():
            try:
                obj.echo(probe).throw(KeyError)
            except KeyError:
                pass
        assert_balanced("thrown into", thrown_into, probe)

        # Awaited where there is no event loop.
        def no_loop():
            coro = obj.echo(probe)
            try:
                coro.send(None)
            except RuntimeError:
                pass
            coro.close()
        assert_balanced("no loop", no_loop, probe)
        assert_no_growth("no loop", no_loop)
        """)
    }

    func test_cancelled_coroutines_give_everything_back() throws {
        try initPy()
        runPython("""
        async def main():
            obj = AsyncTestClass("swift")
            probe = Probe()
            cancelled = AsyncTestClass.cancelled_count()
            before = sys.getrefcount(probe)

            async def cancel_one():
                task = asyncio.create_task(obj.sleep_holding(probe, 30.0))
                await asyncio.sleep(0)
                assert sys.getrefcount(probe) > before, "the running coroutine does not hold its argument"
                task.cancel()
                try:
                    await task
                except asyncio.CancelledError:
                    pass

            for _ in range(25):
                await cancel_one()
            await settled("the cancelled Swift tasks", lambda: AsyncTestClass.cancelled_count() == cancelled + 25)
            await settled("the cancelled coroutines' arguments", lambda: sys.getrefcount(probe) == before)

            async def time_out():
                try:
                    await asyncio.wait_for(obj.sleep_holding(probe, 30.0), 0.001)
                except TimeoutError:
                    pass
            for _ in range(25):
                await time_out()
            await settled("the timed out Swift tasks", lambda: AsyncTestClass.cancelled_count() == cancelled + 50)
            await settled("the timed out coroutines' arguments", lambda: sys.getrefcount(probe) == before)

            # A result that arrives after nobody waits for it is dropped.
            async def abandon():
                task = asyncio.create_task(obj.echo(probe))
                await asyncio.sleep(0)
                task.cancel()
                try:
                    await task
                except asyncio.CancelledError:
                    pass
            for _ in range(25):
                await abandon()
            await settled("results nobody collected", lambda: sys.getrefcount(probe) == before)

        asyncio.run(main())
        """)
    }

    func test_awaiting_python_from_swift_is_balanced() throws {
        try initPy()
        runPython("""
        async def main():
            obj = AsyncTestClass("swift")
            probe = Probe()
            before = sys.getrefcount(probe)
            raised = KeyError("lost")

            async def answer():
                await asyncio.sleep(0)
                return probe

            async def number():
                return 5

            async def broken():
                await asyncio.sleep(0)
                raise raised

            async def broken_new():
                await asyncio.sleep(0)
                raise KeyError(probe)

            async def swallowed(make):
                try:
                    await make()
                except KeyError:
                    pass

            await assert_balanced_async("relay", lambda: obj.relay(answer()), probe, answer)
            await assert_balanced_async("relay, converted", lambda: obj.relay_number(number()), number)
            await assert_balanced_async("relay, dropped", lambda: obj.relay_dropping(answer()), probe)
            await assert_balanced_async("call and await", lambda: obj.call_and_await(asyncio.sleep, 0), asyncio.sleep)
            # The exception comes back as it was raised: nothing but its own
            # traceback refers to it afterwards, and no frame of the loop.
            await assert_balanced_async("relay error", lambda: swallowed(lambda: obj.relay(broken())), raised)
            await assert_balanced_async("relay error, new each time", lambda: swallowed(lambda: obj.relay(broken_new())), probe)

            await assert_no_growth_async("relay", lambda: obj.relay(answer()))
            await assert_no_growth_async("relay, converted", lambda: obj.relay_number(number()))
            # A new exception each time: one that is raised again and again grows its traceback.
            await assert_no_growth_async("relay error", lambda: swallowed(lambda: obj.relay(broken_new())))

            # Cancelled while Swift awaits Python.
            #
            # Counted from the start: XCTest holds on to the last error Swift
            # threw until the next one is thrown, and here that was the
            # exception with the probe in it.
            async def slow():
                await asyncio.sleep(30)
                return probe
            for _ in range(20):
                task = asyncio.create_task(obj.relay(slow()))
                await asyncio.sleep(0.002)
                task.cancel()
                try:
                    await task
                except asyncio.CancelledError:
                    pass
            del task
            await settled("cancelled relays", lambda: sys.getrefcount(probe) == before)

        asyncio.run(main())
        """)
    }

    func test_async_slots_are_balanced() throws {
        try initPy()
        runPython("""
        async def main():
            countdown = AsyncCountdownTestClass(0)

            async def drain():
                return [number async for number in AsyncCountdownTestClass(3)]

            await assert_balanced_async("await object", lambda: countdown, countdown)
            await assert_balanced_async("async for", drain, AsyncCountdownTestClass)
            await assert_no_growth_async("await object", lambda: countdown)
            await assert_no_growth_async("async for", drain, loops=150)

            plain = AsyncDefaultsTestClass()
            assert_balanced("__aiter__", lambda: plain.__aiter__(), plain)

        asyncio.run(main())
        """)
    }
}

//
//  PySlotRefCountTests.swift
//  PySwiftKit
//
//  Reference counting through the type slots, module functions, and Swift
//  closures that call Python.
//

import XCTest
@preconcurrency import CPython
@testable import PySwiftKit
@testable import PySerializing
@testable import PySwiftWrapper

@MainActor
final class PyTypeSlotRefCountTests: XCTestCase {

    func test_sequence_slots() throws {
        try initPy()
        runPython("""
        seq = SequenceTestClass()
        a, b, c = Probe(), Probe(), Probe()
        seq.append(a); seq.append(b)
        assert len(seq) == 2
        assert seq[0] is a and seq[1] is b
        assert a in seq and c not in seq
        assert seq + c == [a, b, c]
        assert seq * 2 == [a, b, a, b]
        assert list(seq) == [a, b], "iteration goes through __getitem__ until IndexError"
        assert str(seq) == "SequenceTestClass with 2 items"
        assert hash(seq) == 2

        assert_balanced("len", lambda: len(seq), a, seq)
        assert_balanced("getitem", lambda: seq[0], a, seq)
        assert_balanced("contains", lambda: (a in seq, c in seq), a, c, seq)
        assert_balanced("concat", lambda: seq + c, a, b, c, seq)
        assert_balanced("repeat", lambda: seq * 3, a, b, seq)
        assert_balanced("iteration", lambda: list(seq), a, b, seq)
        assert_balanced("str and hash", lambda: (str(seq), hash(seq)), seq)
        assert_balanced("index out of range", lambda: swallow(lambda: seq[9]), seq)
        assert_raises("index out of range", IndexError, lambda: seq[9], "index 9 is out of range")
        """)
    }

    func test_sequence_item_assignment_keeps_and_releases() throws {
        try initPy()
        runPython("""
        seq = SequenceTestClass()
        a, b = Probe(), Probe()
        gone_a, gone_b = weakref.ref(a), weakref.ref(b)
        seq.append(a)
        seq[0] = b
        assert seq[0] is b
        del a
        assert gone_a() is None, "the item that was replaced is still alive"
        del b
        assert gone_b() is not None, "the sequence did not keep the item assigned to it"
        c = Probe()
        assert_balanced("item assignment", lambda: (seq.__setitem__(0, c), seq.__setitem__(0, gone_b())), c)
        assert_raises("assignment out of range", IndexError, lambda: seq.__setitem__(5, c), "index 5 is out of range")
        del seq
        assert gone_b() is None, "items outlived the sequence"
        assert_no_growth("sequences", lambda: [SequenceTestClass().append(c) for _ in range(3)])
        """)
    }

    func test_number_slots() throws {
        try initPy()
        runPython("""
        number = NumericTestClass("abc")
        big = 2**40 + 67
        assert number + 5 == 10
        assert_balanced("add", lambda: number + big, big, number)
        assert_balanced("subtract", lambda: number - big, big, number)
        assert_balanced("multiply", lambda: number * big, big, number)
        assert_no_growth("number slots", lambda: (number + big, number - big, number * big))
        assert_no_growth("number instances", lambda: NumericTestClass("abc"))
        """)
    }
}

@MainActor
final class PyMainActorClassSlotTests: XCTestCase {

    /// The `str`, `repr`, `hash` and iterator slots of a `@MainActor` class.
    func test_main_actor_class_slots() throws {
        try initPy()
        var gil = PyGILState_Ensure()
        let wrapped = MainActorSlotTestClass.asPyPointer(MainActorSlotTestClass(count: 3))
        PyGILState_Release(gil)

        runPython("""
        assert str(obj) == "MainActorSlotTestClass(3)"
        assert repr(obj) == "<MainActorSlotTestClass count=3>"
        assert hash(obj) == 3
        assert list(obj) == [0, 1, 2]
        assert list(obj) == [0, 1, 2], "iterating again starts over"
        assert [value for value in obj] == [0, 1, 2]
        assert_balanced("slots", lambda: (str(obj), repr(obj), hash(obj), list(obj)), obj)
        assert_no_growth("slots", lambda: (str(obj), repr(obj), hash(obj), list(obj)))
        """, ["obj": wrapped])

        gil = PyGILState_Ensure()
        XCTAssertEqual(Py_REFCNT(wrapped), 1, "only this test should still hold the object")
        wrapped.decRef()
        PyGILState_Release(gil)
    }

    /// `@PyInit`, `@PyMethod` and `@PyProperty` of a `@MainActor` class, made
    /// and called from Python through a `@MainActor` module.
    func test_main_actor_class_methods() throws {
        try initPy()
        runPython("""
        live = MainActorMethodTestClass.live()
        a, b = Probe(), Probe()
        big = 2**40 + 73
        text = "label nobody else holds " + str(big)

        obj = MainActorMethodTestClass(text)
        assert MainActorMethodTestClass.live() == live + 1
        assert obj.label == text
        assert obj.greet("Py") == text + " greets Py"
        assert obj.echo(a) is a
        assert obj.merge({text: [big]}, {text: [big], "x": [1]}) == {text: [big, big], "x": [1]}

        obj.keep(a); obj.keep(a); obj.keep(b)
        assert obj.kept_count() == 3
        obj.drop_all()
        assert obj.kept_count() == 0

        obj.payload = a
        assert obj.payload is a
        obj.payload = b
        assert obj.payload is b
        obj.payload = None
        assert obj.payload is None

        assert_balanced("greet", lambda: obj.greet(text), obj, text)
        assert_balanced("echo", lambda: obj.echo(a), obj, a)
        assert_balanced("merge", lambda: obj.merge({text: [big]}, {text: [big]}), obj, text, big)
        assert_balanced("keep and drop", lambda: (obj.keep(a), obj.keep(b), obj.drop_all()), obj, a, b)
        assert_balanced("label", lambda: (setattr(obj, "label", text), obj.label), obj, text)
        assert_balanced("payload", lambda: (setattr(obj, "payload", a), obj.payload, setattr(obj, "payload", b), setattr(obj, "payload", None)), obj, a, b)
        assert_balanced("static method", lambda: MainActorMethodTestClass.live(), obj)

        assert_raises("fail", "SwiftError", lambda: obj.fail(text), text)
        assert_raises("greet", TypeError, lambda: obj.greet(big), "expected str, got int")
        assert_raises("merge", TypeError, lambda: obj.merge({}), "merge() takes 2 arguments (1 given)")
        assert_raises("init", TypeError, lambda: MainActorMethodTestClass(big), "expected str, got int")
        assert_no_growth("failed init", lambda: swallow(lambda: MainActorMethodTestClass(big)))
        assert_balanced("fail", lambda: swallow(lambda: obj.fail(text)), obj, text)
        assert_balanced("wrong type", lambda: swallow(lambda: obj.greet(big)), obj, big)

        # Whatever an instance holds goes when the instance does.
        def lifetime():
            made = MainActorMethodTestClass(text)
            made.keep(a); made.keep(b)
            made.payload = a
        assert_balanced("lifetime", lifetime, a, b, text)
        assert_no_growth("lifetime", lifetime)
        assert_no_growth("methods", lambda: (obj.greet(text), obj.echo(a), obj.merge({text: [big]}, {})))

        obj.keep(a); obj.payload = b
        seen = weakref.ref(a)
        del obj, a
        gc.collect()
        assert seen() is None, "the instance kept its object alive after it was freed"
        assert MainActorMethodTestClass.live() == live
        """)
    }

    /// A `@MainActor` module: its functions, and the main-actor classes it lists.
    func test_main_actor_module() throws {
        try initPy()
        runPython("""
        a = Probe()
        big = 2**40 + 79
        text = "key nobody else holds " + str(big)
        table = {text: [big, big], "other": [1]}

        assert pyswiftmainactor.main_echo(a) is a
        assert pyswiftmainactor.main_total(table) == big * 2 + 1
        assert isinstance(pyswiftmainactor.MainActorMethodTestClass, type)
        assert isinstance(pyswiftmainactor.MainActorSlotTestClass, type)

        assert_balanced("main_echo", lambda: pyswiftmainactor.main_echo(a), a)
        assert_balanced("main_total", lambda: pyswiftmainactor.main_total(table), table, text, big)
        assert_raises("main_fail", "SwiftError", lambda: pyswiftmainactor.main_fail(text), text)
        assert_raises("main_total", TypeError, lambda: pyswiftmainactor.main_total({text: [big, text]}), "expected int, got str")
        assert_balanced("main_fail", lambda: swallow(lambda: pyswiftmainactor.main_fail(text)), text)
        assert_no_growth("module functions", lambda: (pyswiftmainactor.main_echo(a), pyswiftmainactor.main_total(table)))
        """)
    }
}

@MainActor
final class PyModuleFunctionRefCountTests: XCTestCase {

    func test_module_functions() throws {
        try initPy()
        runPython("""
        a = Probe()
        big = 2**40 + 71
        text = "key nobody else holds " + str(big)
        table = {text: [big, big], "other": [1]}

        assert pyswiftwrapper.module_echo(a) is a
        assert pyswiftwrapper.module_maybe(a, True) is a
        assert pyswiftwrapper.module_maybe(a, False) is None
        assert pyswiftwrapper.module_total(table) == big * 2 + 1

        assert_balanced("module_echo", lambda: pyswiftwrapper.module_echo(a), a)
        assert_balanced("module_maybe", lambda: (pyswiftwrapper.module_maybe(a, True), pyswiftwrapper.module_maybe(a, False)), a)
        assert_balanced("module_total", lambda: pyswiftwrapper.module_total(table), table, text, big)
        assert_raises("module_fail", "SwiftError", lambda: pyswiftwrapper.module_fail(text), text)
        assert_raises("module_total", TypeError, lambda: pyswiftwrapper.module_total({text: [big, text]}), "expected int, got str")
        assert_raises("module_maybe", TypeError, lambda: pyswiftwrapper.module_maybe(a), "module_maybe() takes 2 arguments (1 given)")
        assert_balanced("module_fail", lambda: swallow(lambda: pyswiftwrapper.module_fail(text)), text)
        assert_no_growth("module functions", lambda: (pyswiftwrapper.module_echo(a), pyswiftwrapper.module_total(table)))
        """)
    }
}

@MainActor
final class PyClosureRefCountTests: XCTestCase {

    func test_python_callables_arriving_as_swift_closures() throws {
        try initPy()
        runPython("""
        obj = ClosureTestClass()
        a = Probe()
        seen = []
        def note(*args): seen.append(args)

        obj.call_with_text(note)
        obj.call_with_object(note, a)
        obj.call_many(note, 3)
        assert seen == [("from swift",), (a,), (0, "call 0"), (1, "call 1"), (2, "call 2")], seen
        seen.clear()

        assert_balanced("call_with_text", lambda: (obj.call_with_text(note), seen.clear()), note, obj)
        assert_balanced("call_with_object", lambda: (obj.call_with_object(note, a), seen.clear()), note, a, obj)
        assert_balanced("call_many", lambda: (obj.call_many(note, 5), seen.clear()), note, obj)
        assert_no_growth("closures over callables", lambda: (obj.call_many(note, 5), obj.call_with_object(note, a), seen.clear()))
        """)
    }

    func test_closures_swift_makes_over_a_callable_it_keeps() throws {
        try initPy()
        runPython("""
        obj = ClosureTestClass()
        a = Probe()
        big = 2**40 + 73
        seen = []
        def note(*args): seen.append(args)

        obj.set_target(note)
        obj.through_closure(a, "text")
        assert seen == [(a, "text")]
        seen.clear()
        assert_balanced("void closure", lambda: (obj.through_closure(a, "text"), seen.clear()), a, note)

        same = lambda target: target
        obj.set_target(same)
        assert obj.through_closure_object(a) is a
        assert_balanced("closure returning an object", lambda: obj.through_closure_object(a), a, same)

        double = lambda value: value * 2
        obj.set_target(double)
        assert obj.through_closure_result(big) == big * 2
        assert_balanced("closure returning a value", lambda: obj.through_closure_result(big), big, double)
        assert_no_growth("closures", lambda: obj.through_closure_result(big))
        """)
    }

    func test_closure_that_is_called_once_lets_go_of_its_callable() throws {
        try initPy()
        runPython("""
        obj = ClosureTestClass()
        seen = []
        def make():
            return lambda text: seen.append(text)
        once = make()
        gone = weakref.ref(once)
        obj.through_closure_once(once, "only once")
        assert seen == ["only once"]
        assert_balanced("once", lambda: obj.through_closure_once(once, "again"), once)
        del once
        assert gone() is None, "the closure kept its callable after its one call"
        assert_no_growth("once", lambda: (obj.through_closure_once(make(), "x"), seen.clear()))

        def make_failing():
            def failing(text): raise ValueError("the one call failed")
            return failing
        failing = make_failing()
        gone = weakref.ref(failing)
        obj.through_closure_once(failing, "x")
        del failing
        # the error was printed, which keeps its traceback (and so the function) in sys
        sys.last_exc = sys.last_value = sys.last_traceback = None
        assert gone() is None, "the closure kept its callable after its one call failed"
        """)
    }
}

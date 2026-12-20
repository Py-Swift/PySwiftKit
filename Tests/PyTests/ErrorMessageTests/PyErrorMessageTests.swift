//
//  PyErrorMessageTests.swift
//  PySwiftKit
//
//  What Python's `except` gets when Swift throws: the right exception class
//  and a message that says what went wrong.
//

import XCTest
@preconcurrency import CPython
@testable import PySwiftKit
@testable import PySerializing
@testable import PySwiftWrapper

@MainActor
final class PyErrorMessageTests: XCTestCase {

    func test_argument_of_the_wrong_type_says_what_was_expected_and_what_arrived() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        a = Probe()
        assert_raises("int", TypeError, lambda: obj.take_int("x"), "expected int, got str")
        assert_raises("int from float", TypeError, lambda: obj.take_int(1.5), "expected int, got float")
        assert_raises("str", TypeError, lambda: obj.take_string(5), "expected str, got int")
        assert_raises("list", TypeError, lambda: obj.take_list(5), "expected list, got int")
        assert_raises("list from tuple", TypeError, lambda: obj.take_list(("a",)), "expected list, got tuple")
        assert_raises("dict", TypeError, lambda: obj.take_dict([]), "expected dict, got list")
        assert_raises("bool", TypeError, lambda: obj.maybe_string("yes"), "expected bool, got str")
        assert_raises("second of three", TypeError, lambda: obj.take_mixed(1, 2, a), "expected str, got int")
        assert_raises("an object of the app", TypeError, lambda: obj.take_int(a), "expected int, got Probe")
        assert_raises("None", TypeError, lambda: obj.take_int(None), "expected int, got NoneType")
        assert_raises("enum", TypeError, lambda: obj.take_color("blue"), "blue is not a value of FixtureColor")
        assert obj.take_color("green") == "green"
        """)
    }

    func test_value_of_the_wrong_type_deep_inside_a_container() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        box = ContainerTestClass()
        assert_raises("list element", TypeError, lambda: obj.take_list(["a", 5]), "expected str, got int")
        assert_raises("dict value", TypeError, lambda: obj.take_dict({"a": "b"}), "expected int, got str")
        assert_raises("dict key", TypeError, lambda: obj.take_dict({1: 2}), "expected str, got int")
        assert_raises("three levels down", TypeError, lambda: box.strict_table({"a": [[1, 2], [3, "x"]]}), "expected int, got str")
        assert_raises("list where a dict belongs", TypeError, lambda: box.strict_table([1]), "expected dict, got list")
        assert_raises("int where a list belongs", TypeError, lambda: box.strict_table({"a": [5]}), "expected list, got int")
        assert_raises("float", TypeError, lambda: box.records([{"a": {"b": [1.5, "x"]}}]), "expected float, got str")
        assert_raises("set", TypeError, lambda: box.names(["a"]), "expected set, got list")
        """)
    }

    func test_assigning_the_wrong_type_to_a_property() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        box = ContainerTestClass()
        assert_raises("int property", TypeError, lambda: setattr(obj, "number", "x"), "expected int, got str")
        assert_raises("str property", TypeError, lambda: setattr(obj, "text", 5), "expected str, got int")
        assert_raises("list property", TypeError, lambda: setattr(obj, "items", "abc"), "expected list, got str")
        assert_raises("nested property", TypeError, lambda: setattr(box, "grid", [[1.5], ["x"]]), "expected float, got str")
        assert_raises("optional property", TypeError, lambda: setattr(box, "note", 5), "expected str, got int")
        obj.number = 3
        assert obj.number == 3, "a failed assignment must not get in the way of the next one"
        """)
    }

    func test_swift_errors_say_what_they_are() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        error = assert_raises("enum case", "SwiftError", obj.throws_plain, "FixtureError.plain")
        assert type(error).__module__ == "pyswiftkit", type(error).__module__
        assert isinstance(error, Exception)
        assert_raises("enum case with a payload", "SwiftError", lambda: obj.throws_detailed("boom"), 'FixtureError.detailed(reason: "boom")')
        assert_raises("LocalizedError", "SwiftError", obj.throws_localized, "the fixture could not finish its work")
        assert_raises("CustomStringConvertible", "SwiftError", obj.throws_described, "fixture described error")
        assert_raises("NSError", "SwiftError", obj.throws_nserror, "the fixture ran out of luck")

        # one class for all of them, so `except SwiftError` works
        try:
            obj.throws_localized()
        except type(error) as caught:
            assert "could not finish" in str(caught)
        """)
    }

    func test_python_exception_classes_chosen_in_swift() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        assert_raises("PyStandardException", ValueError, obj.throws_standard)
        assert_raises("the app's own PyException", LookupError, lambda: obj.throws_lookup("thing"), "thing")
        assert_raises("message set before throwing", OverflowError, lambda: obj.throws_with_message("far too much"), "far too much")
        root = GraphNodeTestClass("root")
        assert_raises("message set before throwing", IndexError, lambda: root.child(99), "root has 0 children, there is no child 99")
        """)
    }

    func test_python_errors_come_back_as_they_were() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        a = Probe()
        assert_raises("missing attribute", AttributeError, lambda: obj.read_attribute(a, "missing"), "'Probe' object has no attribute 'missing'")
        a.amount = "text"
        assert_raises("attribute of the wrong type", TypeError, lambda: obj.read_int_attribute(a, "amount"), "expected int, got str")

        class AppError(Exception):
            pass
        raised = AppError("the app's own error", 42)
        def boom(*args):
            raise raised
        obj.set_callbacks(boom, boom, boom)
        error = assert_raises("callback raising", AppError, lambda: obj.run_callback_result(1), "the app's own error")
        assert error is raised, "Python must get the very exception the callback raised"
        assert error.args == ("the app's own error", 42)
        error = assert_raises("callback raising", AppError, lambda: obj.run_callback_object(a))
        assert error is raised

        obj.set_callbacks(boom, lambda value: a, boom)
        assert_raises("callback result of the wrong type", TypeError, lambda: obj.run_callback_result(1), "expected int, got Probe")

        root = GraphNodeTestClass("root")
        root.add_child(a)
        assert_raises("Swift calling Python directly", AppError, lambda: root.sum_children(boom), "the app's own error")
        assert_raises("result of the wrong type", TypeError, lambda: root.sum_children(lambda child: "text"), "expected int, got str")
        """)
    }

    func test_wrong_number_of_arguments() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        a = Probe()
        assert_raises("too few", TypeError, lambda: obj.take_two(a), "take_two() takes 2 arguments (1 given)")
        assert_raises("too many", TypeError, lambda: obj.take_two(a, a, a), "take_two() takes 2 arguments (3 given)")
        assert_raises("none", TypeError, lambda: obj.take_mixed(), "take_mixed() takes 3 arguments (0 given)")
        assert_raises("one-argument method", TypeError, lambda: obj.take_int())
        assert_raises("no-argument method", TypeError, lambda: obj.throws_plain(1))
        """)
    }

    func test_init_errors() throws {
        try initPy()
        runPython("""
        assert_raises("init that throws", "SwiftError", lambda: ThrowingInitTestClass(-1, "x"), 'FixtureError.detailed(reason: "size -1 is negative")')
        assert_raises("wrong type", TypeError, lambda: ThrowingInitTestClass("x", "y"), "expected int, got str")
        assert_raises("wrong type by keyword", TypeError, lambda: ThrowingInitTestClass(size=1, name=2), "expected str, got int")
        assert_raises("too few", TypeError, lambda: ThrowingInitTestClass(1), "ThrowingInitTestClass() takes 2 arguments (size, name)")
        assert_raises("none", TypeError, lambda: ThrowingInitTestClass(), "ThrowingInitTestClass() takes 2 arguments (size, name)")
        assert_raises("misspelled keyword", KeyError, lambda: ThrowingInitTestClass(1, nam="x"), "name")
        assert_raises("one-argument init, none given", TypeError, lambda: GraphNodeTestClass(), "GraphNodeTestClass() takes 1 argument (name)")
        assert_raises("one-argument init, wrong type", TypeError, lambda: GraphNodeTestClass(7), "expected str, got int")
        assert_raises("one-argument main-actor init, none given", TypeError, lambda: MainActorMethodTestClass(), "MainActorMethodTestClass() takes 1 argument (label)")
        def failed_init():
            swallow(lambda: GraphNodeTestClass())
            # the IndexError is printed on the way, and Python keeps the last printed error
            sys.last_exc = sys.last_value = sys.last_traceback = sys.last_type = None
        assert_no_growth("one-argument init, none given", failed_init)
        assert ThrowingInitTestClass(2, "ok").get_size() == 2, "a failed init must not get in the way of the next one"
        """)
    }

    func test_error_then_success_then_error() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        for _ in range(50):
            assert_raises("first", TypeError, lambda: obj.take_int("x"), "expected int, got str")
            assert obj.take_int(1) == 2
            assert_raises("second", "SwiftError", obj.throws_plain, "FixtureError.plain")
            assert obj.take_string("a") == "a!"
            assert_raises("third", TypeError, lambda: obj.take_list([1]), "expected str, got int")
            assert_raises("fourth", ValueError, obj.throws_standard)
        """)
    }

    // MARK: Swift side

    func test_failed_cast_leaves_no_python_error_for_swift_code_that_catches() throws {
        try initPy()
        try withGIL {
            let text = "not a number".pyPointer()
            defer { text.decRef() }
            XCTAssertThrowsError(try Int.casted(from: text)) { error in
                XCTAssertEqual(error as? PyStandardException, .typeError)
            }
            XCTAssertThrowsError(try [String: [Int]].casted(from: text)) { error in
                XCTAssertEqual(error as? PyStandardException, .typeError)
            }
            // str keeps the case it always threw; Python still sees a TypeError
            let number = 5.pyPointer()
            defer { number.decRef() }
            XCTAssertThrowsError(try String.casted(from: number)) { error in
                XCTAssertEqual(error as? PyStandardException, .unicodeError)
            }
            XCTAssertNoPyError("a cast that throws must leave Python's error indicator alone")
            forgetLastPyError()
        }
    }

    func test_text_of_swift_errors() throws {
        XCTAssertEqual(pyErrorMessage(for: FixtureError.plain), "FixtureError.plain")
        XCTAssertEqual(pyErrorMessage(for: FixtureError.detailed(reason: "why")), #"FixtureError.detailed(reason: "why")"#)
        XCTAssertEqual(pyErrorMessage(for: FixtureLocalizedError()), "the fixture could not finish its work")
        XCTAssertEqual(pyErrorMessage(for: FixtureDescribedError()), "fixture described error")
        XCTAssertEqual(
            pyErrorMessage(for: NSError(domain: "D", code: 1, userInfo: [NSLocalizedDescriptionKey: "plain words"])),
            "plain words"
        )
        XCTAssertEqual(pyErrorMessage(for: FixtureLookupError(name: "x")), #"FixtureLookupError(name: "x")"#)
    }
}

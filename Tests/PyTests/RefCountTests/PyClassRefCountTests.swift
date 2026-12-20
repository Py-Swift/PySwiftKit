//
//  PyClassRefCountTests.swift
//  PySwiftKit
//
//  Reference counting through the code `@PyClass`, `@PyMethod`, `@PyProperty`,
//  `@PyInit` and `@PyCall` generate, driven from Python the way an app uses it.
//

import XCTest
@preconcurrency import CPython
@testable import PySwiftKit
@testable import PySerializing
@testable import PySwiftWrapper

@MainActor
final class PyClassLifecycleRefCountTests: XCTestCase {

    func test_swift_object_lives_exactly_as_long_as_the_python_object() throws {
        try initPy()
        runPython("""
        live = RefCountTestClass.live_count()
        obj = RefCountTestClass()
        other = obj
        assert RefCountTestClass.live_count() == live + 1
        del obj
        assert RefCountTestClass.live_count() == live + 1, "freed while Python still refers to it"
        del other
        assert RefCountTestClass.live_count() == live, "the Swift object outlived its Python object"

        many = [RefCountTestClass() for _ in range(200)]
        assert RefCountTestClass.live_count() == live + 200
        del many[::2]
        assert RefCountTestClass.live_count() == live + 100
        del many
        assert RefCountTestClass.live_count() == live
        """)
    }

    func test_instance_dict_is_released_with_the_instance() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        probe = Probe()
        gone = weakref.ref(probe)
        obj.extra = probe
        obj.more = [probe, {"again": (probe, probe)}]
        del probe
        assert gone() is not None
        del obj
        assert gone() is None, "what the instance __dict__ held outlived the instance"
        """)
    }

    func test_creating_and_dropping_instances_leaves_nothing_behind() throws {
        try initPy()
        runPython("""
        live = RefCountTestClass.live_count()

        assert_no_growth("bare instances", lambda: RefCountTestClass())

        def with_attributes():
            obj = RefCountTestClass()
            obj.extra = [1.5, "text", {"k": [1, 2, 3]}]
            obj.number = 7
            obj.items = ["a", "b"]
        assert_no_growth("instances with attributes", with_attributes)

        assert_no_growth("instances with init arguments", lambda: ThrowingInitTestClass(3, "name"))
        assert_no_growth("instances with keyword arguments", lambda: ThrowingInitTestClass(size=3, name="name"))
        assert RefCountTestClass.live_count() == live
        """)
    }

    func test_python_subclasses() throws {
        try initPy()
        runPython("""
        class Tracked(RefCountTestClass):
            def __init__(self, payload):
                super().__init__()
                self.payload = payload

            def take_int(self, value):
                return super().take_int(value) * 2

        live = RefCountTestClass.live_count()
        probe = Probe()
        gone_probe = weakref.ref(probe)
        sub = Tracked(probe)
        gone_sub = weakref.ref(sub)
        del probe
        assert RefCountTestClass.live_count() == live + 1
        assert sub.take_int(4) == 10
        assert sub.payload is gone_probe()
        del sub
        assert gone_sub() is None
        assert gone_probe() is None, "the subclass instance's attributes outlived it"
        assert RefCountTestClass.live_count() == live

        assert_no_growth("subclass instances", lambda: Tracked([1, 2, 3]))
        assert RefCountTestClass.live_count() == live
        """)
    }

    func test_init_called_again_replaces_the_swift_object() throws {
        try initPy()
        runPython("""
        live = RefCountTestClass.live_count()
        obj = RefCountTestClass()
        obj.__init__()
        obj.__init__()
        assert RefCountTestClass.live_count() == live + 1, "each __init__ left another Swift object behind"
        del obj
        assert RefCountTestClass.live_count() == live

        sized = ThrowingInitTestClass(1, "a")
        sized.__init__(2, "b")
        assert sized.get_size() == 2
        """)
    }

    func test_init_arguments_are_borrowed() throws {
        try initPy()
        runPython("""
        big = 2**40 + 11
        name = "a name nobody else holds " + str(big)
        assert ThrowingInitTestClass(big, name).get_size() == big
        assert ThrowingInitTestClass(size=big, name=name).get_size() == big
        assert ThrowingInitTestClass(big, name=name).get_size() == big
        assert_balanced("positional", lambda: ThrowingInitTestClass(big, name), big, name)
        assert_balanced("keywords", lambda: ThrowingInitTestClass(size=big, name=name), big, name)
        assert_balanced("mixed", lambda: ThrowingInitTestClass(big, name=name), big, name)
        """)
    }

    /// An init whose one parameter is a Python object.
    func test_init_with_one_object_argument() throws {
        try initPy()
        runPython("""
        a, b = Probe(), Probe()
        holder = PointerInitTestClass(a)
        assert holder.get() is a
        assert sys.getrefcount(a) == sys.getrefcount(b) + 1, "the instance keeps exactly one reference"
        holder.__init__(b)
        assert holder.get() is b
        assert sys.getrefcount(a) == sys.getrefcount(b) - 1, "the first object was let go"
        del holder

        maybe = OptionalPointerInitTestClass(a)
        assert maybe.get() is a
        assert OptionalPointerInitTestClass(None).get() is None
        del maybe

        assert_balanced("object init", lambda: PointerInitTestClass(a), a)
        assert_balanced("object init, then get", lambda: PointerInitTestClass(a).get(), a)
        assert_balanced("optional object init", lambda: (OptionalPointerInitTestClass(a).get(), OptionalPointerInitTestClass(None).get()), a)
        assert_no_growth("object init", lambda: (PointerInitTestClass(a), OptionalPointerInitTestClass(a), OptionalPointerInitTestClass(None)))

        assert ThrowingPointerInitTestClass(a).get() is a
        assert_balanced("throwing object init", lambda: ThrowingPointerInitTestClass(a).get(), a)
        assert_raises("throwing object init", "SwiftError", lambda: ThrowingPointerInitTestClass(None), "None is not kept")
        assert_no_growth("throwing object init", lambda: (ThrowingPointerInitTestClass(a), swallow(lambda: ThrowingPointerInitTestClass(None))))

        seen = weakref.ref(a)
        holder = PointerInitTestClass(a)
        del a
        assert seen() is not None, "the instance should keep its object alive"
        del holder
        assert seen() is None, "the instance kept its object alive after it was freed"
        """)
    }

    /// The same inits called with no argument at all.
    func test_init_with_one_object_argument_missing() throws {
        try initPy()
        runPython("""
        assert_raises("object init", TypeError, lambda: PointerInitTestClass(), "PointerInitTestClass() takes 1 argument (target)")
        assert_raises("optional object init", TypeError, lambda: OptionalPointerInitTestClass(), "OptionalPointerInitTestClass() takes 1 argument (target)")
        assert_raises("throwing object init", TypeError, lambda: ThrowingPointerInitTestClass(), "ThrowingPointerInitTestClass() takes 1 argument (object)")
        def failed_inits():
            swallow(lambda: PointerInitTestClass())
            swallow(lambda: OptionalPointerInitTestClass())
            swallow(lambda: ThrowingPointerInitTestClass())
            sys.last_exc = sys.last_value = sys.last_traceback = sys.last_type = None
        assert_no_growth("object init without its argument", failed_inits)
        """)
    }

    func test_init_that_fails_leaves_nothing_behind() throws {
        try initPy()
        runPython("""
        big = 2**40 + 13
        name = "another name nobody else holds " + str(big)
        assert_raises("init that throws", "SwiftError", lambda: ThrowingInitTestClass(-1, name))
        assert_raises("init with a wrong argument", TypeError, lambda: ThrowingInitTestClass(name, name))
        assert_balanced("init that throws", lambda: swallow(lambda: ThrowingInitTestClass(-big, name)), big, name)
        assert_balanced("init with a wrong argument", lambda: swallow(lambda: ThrowingInitTestClass(name, big)), big, name)
        assert_no_growth("init that throws", lambda: swallow(lambda: ThrowingInitTestClass(-1, "x")))
        assert_no_growth("init with a wrong argument", lambda: swallow(lambda: ThrowingInitTestClass("x", "y")))
        assert_no_growth("init with too few arguments", lambda: swallow(lambda: ThrowingInitTestClass(1)))
        """)
    }
}

@MainActor
final class PyMethodRefCountTests: XCTestCase {

    func test_object_arguments_are_borrowed() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        a, b = Probe(), Probe()
        assert obj.take_object(a) is None
        assert_balanced("take_object", lambda: obj.take_object(a), a, obj)
        assert_balanced("take_two", lambda: obj.take_two(a, b), a, b, obj)
        assert obj.take_mixed(3, "x", a) == "3x"
        assert_balanced("take_mixed", lambda: obj.take_mixed(3, "x", a), a, obj)
        """)
    }

    func test_object_results_are_new_references() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        a = Probe()
        assert obj.echo_object(a) is a
        assert_balanced("echo_object", lambda: obj.echo_object(a), a)
        assert obj.wrap_in_list(a) == [a, a]
        assert_balanced("wrap_in_list", lambda: obj.wrap_in_list(a), a)
        kept = [obj.echo_object(a) for _ in range(10)]
        count = sys.getrefcount(a)
        del kept
        assert sys.getrefcount(a) == count - 10
        """)
    }

    func test_optional_object_results() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        a = Probe()
        assert obj.echo_optional(a) is a
        assert obj.echo_optional(None) is None
        assert_balanced("echo_optional", lambda: obj.echo_optional(a), a)
        assert obj.nothing() is None, "a Swift nil must arrive as None"
        assert_no_growth("nothing", lambda: obj.nothing())
        """)
    }

    func test_optional_value_results() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        assert obj.maybe_string(True) == "here"
        assert obj.maybe_string(False) is None, "a Swift nil must arrive as None"
        assert_no_growth("maybe_string", lambda: (obj.maybe_string(True), obj.maybe_string(False)))
        """)
    }

    func test_converted_arguments_and_results() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        big = 2**40 + 17
        text = "text nobody else holds " + str(big)
        words = [text, text + "!", text]
        counts = {text: big, text + "?": big + 1}

        assert obj.take_int(big) == big + 1
        assert obj.take_string(text) == text + "!"
        assert obj.take_list(words) == words
        assert obj.take_dict(counts) == counts

        assert_balanced("take_int", lambda: obj.take_int(big), big)
        assert_balanced("take_string", lambda: obj.take_string(text), text)
        assert_balanced("take_list", lambda: obj.take_list(words), words, text)
        assert_balanced("take_dict", lambda: obj.take_dict(counts), counts, text, big)

        def all_of_them():
            obj.take_int(big); obj.take_string(text); obj.take_list(words); obj.take_dict(counts)
        assert_no_growth("converted arguments and results", all_of_them)
        """)
    }

    func test_arguments_of_the_wrong_type_leave_everything_as_it_was() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        a = Probe()
        text = "text nobody else holds " + str(2**40 + 19)
        mixed = [text, 5, text]

        assert_raises("take_int(str)", TypeError, lambda: obj.take_int(text))
        assert_raises("take_list([str, int])", TypeError, lambda: obj.take_list(mixed))
        assert_raises("take_mixed", TypeError, lambda: obj.take_mixed(text, text, a))

        assert_balanced("take_int(str)", lambda: swallow(lambda: obj.take_int(text)), text, obj)
        assert_balanced("take_list([str, int])", lambda: swallow(lambda: obj.take_list(mixed)), mixed, text, obj)
        assert_balanced("take_mixed", lambda: swallow(lambda: obj.take_mixed(text, text, a)), text, a, obj)
        assert_no_growth("failed conversions", lambda: swallow(lambda: obj.take_list(mixed)))
        """)
    }

    func test_throwing_methods_leave_everything_as_it_was() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        a = Probe()
        reason = "a reason nobody else holds " + str(2**40 + 23)

        assert_balanced("throws_plain", lambda: swallow(obj.throws_plain), obj)
        assert_balanced("throws_detailed", lambda: swallow(lambda: obj.throws_detailed(reason)), reason, obj)
        assert_balanced("throws_lookup", lambda: swallow(lambda: obj.throws_lookup(reason)), reason, obj)
        assert_balanced("throws_with_message", lambda: swallow(lambda: obj.throws_with_message(reason)), reason, obj)
        assert_balanced("read_attribute", lambda: swallow(lambda: obj.read_attribute(a, "missing")), a, obj)
        a.amount = reason
        assert_balanced("read_int_attribute", lambda: swallow(lambda: obj.read_int_attribute(a, "amount")), a, reason, obj)
        assert obj.read_attribute(a, "amount") is reason
        assert_balanced("read_attribute", lambda: obj.read_attribute(a, "amount"), a, reason)

        def every_error():
            for call in (obj.throws_plain, obj.throws_localized, obj.throws_described, obj.throws_nserror, obj.throws_standard):
                swallow(call)
        assert_no_growth("throwing methods", every_error)
        """)
    }

    func test_calling_with_the_wrong_number_of_arguments() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        a, b, c = Probe(), Probe(), Probe()
        assert_raises("take_two(a)", TypeError, lambda: obj.take_two(a))
        assert_raises("take_two(a, b, c)", TypeError, lambda: obj.take_two(a, b, c))
        assert_raises("take_mixed(1)", TypeError, lambda: obj.take_mixed(1))
        assert_balanced("take_two(a, b, c)", lambda: swallow(lambda: obj.take_two(a, b, c)), a, b, c, obj)
        """)
    }
}

@MainActor
final class PyPropertyRefCountTests: XCTestCase {

    func test_value_properties() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        big = 2**40 + 29
        text = "text nobody else holds " + str(big)
        words = [text, text]

        obj.number = big
        obj.text = text
        obj.items = words
        assert (obj.number, obj.text, obj.items) == (big, text, words)

        def set_and_get():
            obj.number = big; obj.text = text; obj.items = words
            return obj.number, obj.text, obj.items
        assert_balanced("value properties", set_and_get, big, text, words, obj)
        assert_no_growth("value properties", set_and_get)
        """)
    }

    func test_assigning_the_wrong_type_raises_and_keeps_the_old_value() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        obj.number = 5
        text = "text nobody else holds " + str(2**40 + 31)
        assert_raises("number = str", TypeError, lambda: setattr(obj, "number", text))
        assert obj.number == 5
        assert_raises("items = [str, int]", TypeError, lambda: setattr(obj, "items", [text, 1]))
        assert_balanced("number = str", lambda: swallow(lambda: setattr(obj, "number", text)), text, obj)
        assert_no_growth("failed assignments", lambda: swallow(lambda: setattr(obj, "items", [text, 1])))
        """)
    }

    func test_object_property_keeps_what_is_assigned_to_it() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        assert obj.stored is None

        first = Probe()
        first_gone = weakref.ref(first)
        obj.stored = first
        assert obj.stored is first
        assert_balanced("reading the property", lambda: obj.stored, first)
        del first
        assert first_gone() is not None, "the property did not keep the object assigned to it"
        assert obj.stored is first_gone()

        second = Probe()
        second_gone = weakref.ref(second)
        obj.stored = second
        assert first_gone() is None, "the value that was replaced is still alive"
        del second
        assert second_gone() is not None

        del obj
        assert second_gone() is None, "the last value outlived the object"
        """)
    }

    func test_object_property_assignments_are_balanced() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        a, b = Probe(), Probe()
        obj.stored = a
        def swap():
            obj.stored = b
            obj.stored = a
            obj.stored = a
        assert_balanced("assigning the property", swap, a, b)
        assert_no_growth("assigning the property", lambda: setattr(obj, "stored", [1, 2, 3]))
        obj.stored = None
        assert obj.stored is None
        """)
    }

    func test_nested_container_properties() throws {
        try initPy()
        runPython("""
        box = ContainerTestClass()
        big = 2**40 + 37
        text = "key nobody else holds " + str(big)
        grid = [[1.5, 2.5], [], [float(big)]]
        index = {text: [[big, 1], [2]], "empty": []}
        limits = {text: big, "none": None}

        box.grid = grid
        box.index = index
        box.limits = limits
        box.note = text
        assert (box.grid, box.index, box.limits, box.note) == (grid, index, limits, text)
        box.note = None
        assert box.note is None

        def set_and_get():
            box.grid = grid; box.index = index; box.limits = limits; box.note = text
            return box.grid, box.index, box.limits, box.note
        assert_balanced("nested properties", set_and_get, grid, index, limits, text, big)
        assert_no_growth("nested properties", set_and_get)
        """)
    }
}

@MainActor
final class PyCallRefCountTests: XCTestCase {

    func test_callbacks_get_borrowed_arguments_and_give_back_new_results() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        seen = []
        def plain(text, target): seen.append((text, target))
        def double(value): return value * 2
        def same(target): return target
        obj.set_callbacks(plain, double, same)

        a = Probe()
        big = 2**40 + 41
        obj.run_callback(a)
        assert seen == [("from swift", a)]
        seen.clear()
        assert obj.run_callback_result(big) == big * 2
        assert obj.run_callback_object(a) is a

        assert_balanced("run_callback", lambda: (obj.run_callback(a), seen.clear()), a, plain)
        assert_balanced("run_callback_result", lambda: obj.run_callback_result(big), big, double)
        assert_balanced("run_callback_object", lambda: obj.run_callback_object(a), a, same)

        def all_of_them():
            obj.run_callback(a); seen.clear(); obj.run_callback_result(big); obj.run_callback_object(a)
        assert_no_growth("callbacks", all_of_them)
        """)
    }

    func test_object_keeps_its_callbacks_and_lets_go_of_them() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        def make(): return lambda *args: None
        first = [make(), make(), make()]
        gone = [weakref.ref(f) for f in first]
        obj.set_callbacks(*first)
        del first
        assert all(g() is not None for g in gone), "the object did not keep its callbacks"
        obj.set_callbacks(make(), make(), make())
        assert all(g() is None for g in gone), "replaced callbacks are still alive"

        last = [make(), make(), make()]
        gone = [weakref.ref(f) for f in last]
        obj.set_callbacks(*last)
        del last
        del obj
        assert all(g() is None for g in gone), "callbacks outlived the object"
        """)
    }

    func test_callback_that_raises_leaves_everything_as_it_was() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        def boom(*args): raise ValueError("the callback went wrong")
        obj.set_callbacks(boom, boom, boom)
        a = Probe()
        big = 2**40 + 43

        assert_raises("callback result", ValueError, lambda: obj.run_callback_result(big), "the callback went wrong")
        assert_raises("callback object", ValueError, lambda: obj.run_callback_object(a), "the callback went wrong")
        assert_balanced("callback result", lambda: swallow(lambda: obj.run_callback_result(big)), big, boom, obj)
        assert_balanced("callback object", lambda: swallow(lambda: obj.run_callback_object(a)), a, boom, obj)
        assert_no_growth("callbacks that raise", lambda: swallow(lambda: obj.run_callback_object(a)))
        """)
    }

    func test_callback_result_of_the_wrong_type_is_released() throws {
        try initPy()
        runPython("""
        obj = RefCountTestClass()
        made = []
        def wrong(value):
            result = Probe()
            made.append(weakref.ref(result))
            return result
        obj.set_callbacks(wrong, wrong, wrong)
        assert_raises("callback result of the wrong type", TypeError, lambda: obj.run_callback_result(1))
        assert made and all(ref() is None for ref in made), "the result that could not be converted was never released"
        made.clear()
        assert_no_growth("callback results of the wrong type", lambda: (swallow(lambda: obj.run_callback_result(1)), made.clear()))
        # the GIL must still be usable: one more round trip through Swift and back
        obj.set_callbacks(wrong, lambda value: value + 1, wrong)
        assert obj.run_callback_result(1) == 2
        """)
    }
}

@MainActor
final class PyClassObjectGraphRefCountTests: XCTestCase {

    func test_tree_built_in_swift_is_freed_from_the_root() throws {
        try initPy()
        runPython("""
        live = GraphNodeTestClass.live_count()
        root = GraphNodeTestClass("root")
        root.grow(4, 3)
        assert root.subtree_size() == 121
        assert GraphNodeTestClass.live_count() == live + 121

        branch = root.child(0)
        assert branch.name == "root.0"
        assert branch.child_count() == 3
        assert branch.child(2).child(1).name == "root.0.2.1"
        del root
        assert GraphNodeTestClass.live_count() == live + 40, "only the branch Python still holds may stay"
        assert branch.subtree_size() == 40
        del branch
        assert GraphNodeTestClass.live_count() == live
        """)
    }

    func test_growing_and_dropping_trees_leaves_nothing_behind() throws {
        try initPy()
        runPython("""
        live = GraphNodeTestClass.live_count()
        def tree():
            root = GraphNodeTestClass("root")
            root.grow(3, 3)
            leaf = root.child(1).child(2).child(0)
            leaf.set_tag("payload", [1, 2, {"deep": (3, 4)}])
            return root.subtree_size()
        assert tree() == 40
        assert_no_growth("trees", tree, loops=200)
        assert GraphNodeTestClass.live_count() == live
        """)
    }

    func test_children_are_kept_and_released() throws {
        try initPy()
        runPython("""
        live = GraphNodeTestClass.live_count()
        root = GraphNodeTestClass("root")
        probes = [Probe() for _ in range(8)]
        gone = [weakref.ref(p) for p in probes]
        for probe in probes:
            root.add_child(probe)
        del probe
        kid = root.make_child("kid")
        kid.add_child(probes[0])
        assert root.child_count() == 9
        assert root.all_children() == probes + [kid]
        assert root.child(8) is kid

        assert_balanced("all_children", lambda: root.all_children(), probes[1], probes[7], kid)
        assert_balanced("child", lambda: root.child(3), probes[3])
        assert_balanced("child(8)", lambda: root.child(8), kid)
        assert_balanced("child out of range", lambda: swallow(lambda: root.child(99)), root)

        del probes
        assert all(g() is not None for g in gone), "the node did not keep its children"
        root.remove_children()
        assert gone[0]() is not None, "kid still holds the first probe"
        assert all(g() is None for g in gone[1:]), "removed children are still alive"
        assert GraphNodeTestClass.live_count() == live + 2
        del kid
        assert gone[0]() is None
        assert GraphNodeTestClass.live_count() == live + 1
        del root
        assert GraphNodeTestClass.live_count() == live
        """)
    }

    func test_node_passed_to_swift_as_its_own_type() throws {
        try initPy()
        runPython("""
        live = GraphNodeTestClass.live_count()
        donor = GraphNodeTestClass("donor")
        probes = [Probe() for _ in range(4)]
        gone = [weakref.ref(p) for p in probes]
        for probe in probes:
            donor.add_child(probe)
        del probe
        heir = GraphNodeTestClass("heir")
        heir.adopt_children_of(donor)
        assert heir.all_children() == probes
        heir.remove_children()
        assert_balanced("passing a node", lambda: (heir.adopt_children_of(donor), heir.remove_children()), donor, heir, *probes)
        heir.adopt_children_of(donor)
        del donor, probes
        assert all(g() is not None for g in gone)
        del heir
        assert all(g() is None for g in gone)
        assert GraphNodeTestClass.live_count() == live
        """)
    }

    func test_tags_are_kept_replaced_and_released() throws {
        try initPy()
        runPython("""
        node = GraphNodeTestClass("node")
        a, b, c = Probe(), Probe(), Probe()
        gone = [weakref.ref(p) for p in (a, b, c)]
        node.set_tag("first", a)
        node.set_tag("second", b)
        assert node.tag("first") is a
        assert node.tag("missing") is None, "a Swift nil must arrive as None"
        assert node.all_tags() == {"first": a, "second": b}

        assert_balanced("tag", lambda: node.tag("first"), a)
        assert_balanced("all_tags", lambda: node.all_tags(), a, b)
        assert_balanced("set_tag", lambda: (node.set_tag("first", c), node.set_tag("first", a)), a, c)

        node.set_tag("first", c)
        del a
        assert gone[0]() is None, "the tag that was replaced is still alive"
        node.replace_tags({"only": b})
        del c
        assert gone[2]() is None, "tags that were replaced are still alive"
        assert node.all_tags() == {"only": b}
        fresh = {"x": b, "y": b}
        assert_balanced("replace_tags", lambda: node.replace_tags(fresh), b, fresh)
        del b, fresh
        assert gone[1]() is not None
        del node
        assert gone[1]() is None, "tags outlived the node"
        """)
    }

    func test_swift_calling_python_for_every_child() throws {
        try initPy()
        runPython("""
        root = GraphNodeTestClass("root")
        probes = [Probe() for _ in range(5)]
        for probe in probes:
            root.add_child(probe)
        kid = root.make_child("kid")

        assert root.sum_children(lambda child: 2) == 12
        assert root.filter_children(lambda child: isinstance(child, GraphNodeTestClass)) == [("kid", kid)]
        assert root.filter_children(lambda child: child is probes[2]) == [(None, probes[2])]

        big = 2**40 + 47
        visit = lambda child: big
        keep = lambda child: True
        assert_balanced("sum_children", lambda: root.sum_children(visit), big, visit, kid, *probes)
        assert_balanced("filter_children", lambda: root.filter_children(keep), keep, kid, *probes)
        assert_no_growth("visiting children", lambda: (root.sum_children(visit), root.filter_children(keep)))

        def fails_half_way(child):
            if child is probes[3]:
                raise KeyError("no such child")
            return 1
        assert_raises("visitor that raises", KeyError, lambda: root.sum_children(fails_half_way), "no such child")
        assert_raises("visitor with a wrong result", TypeError, lambda: root.sum_children(lambda child: "text"))
        assert_balanced("visitor that raises", lambda: swallow(lambda: root.sum_children(fails_half_way)), fails_half_way, kid, *probes)
        assert_balanced("filter that raises", lambda: swallow(lambda: root.filter_children(fails_half_way)), fails_half_way, kid, *probes)
        """)
    }
}

@MainActor
final class PyClassNestedContainerRefCountTests: XCTestCase {

    func test_nested_containers_come_back_equal() throws {
        try initPy()
        runPython("""
        box = ContainerTestClass()
        big = 2**40 + 53

        matrix = [[1, 2, 3], [], [big, -5]]
        assert box.matrix(matrix) == matrix
        table = {"a": [[1, 2], [3]], "b": [], "c": [[big]]}
        assert box.table(table) == table
        records = [{"x": {"y": [1.5, 2.5], "z": []}}, {}, {"w": {"v": [0.25]}}]
        assert box.records(records) == records
        sparse = {"a": [1, None, 3], "b": [None], "c": []}
        assert box.sparse(sparse) == sparse
        rows = [["a", "b"], None, []]
        assert box.maybe_rows(rows) == rows
        assert box.maybe_table(None) is None
        assert box.maybe_table({"k": ["v", "w"]}) == {"k": ["v", "w"]}
        assert box.names({"a", "b", "c"}) == {"a", "b", "c"}
        blob = bytes(range(256)) * 4
        assert box.bytes(blob) == blob
        assert box.bytes(bytearray(blob)) == blob
        assert box.bytes(memoryview(blob)) == blob
        assert box.chunks([blob, b"", blob[:7]]) == [blob, b"", blob[:7]]
        """)
    }

    func test_nested_containers_are_only_borrowed() throws {
        try initPy()
        runPython("""
        box = ContainerTestClass()
        big = 2**40 + 59
        text = "text nobody else holds " + str(big)
        real = float(big) + 0.5
        blob = bytes(range(256)) * 4

        matrix = [[big, big], [big]]
        table = {text: [[big], [big, big]], text + "2": []}
        records = [{text: {text: [real, real]}}, {text: {}}]
        sparse = {text: [big, None, big]}
        rows = [[text, text], None]
        names = {text, text + "3"}
        chunks = [blob, blob]

        assert_balanced("matrix", lambda: box.matrix(matrix), matrix, matrix[0], big)
        assert_balanced("table", lambda: box.table(table), table, table[text], text, big)
        assert_balanced("records", lambda: box.records(records), records, records[0], records[0][text], text, real)
        assert_balanced("sparse", lambda: box.sparse(sparse), sparse, text, big)
        assert_balanced("maybe_rows", lambda: box.maybe_rows(rows), rows, rows[0], text)
        assert_balanced("maybe_table", lambda: (box.maybe_table(table and None), box.maybe_table({text: rows[0]})), rows[0], text)
        assert_balanced("names", lambda: box.names(names), names, text)
        assert_balanced("bytes", lambda: box.bytes(blob), blob)
        assert_balanced("bytes from a memoryview", lambda: box.bytes(memoryview(blob)), blob)
        assert_balanced("chunks", lambda: box.chunks(chunks), chunks, blob)

        def all_of_them():
            box.matrix(matrix); box.table(table); box.records(records); box.sparse(sparse)
            box.maybe_rows(rows); box.names(names); box.bytes(blob); box.chunks(chunks)
        assert_no_growth("nested containers", all_of_them, loops=500)
        """)
    }

    func test_objects_inside_containers() throws {
        try initPy()
        runPython("""
        box = ContainerTestClass()
        a, b = Probe(), Probe()
        objects = {"a": a, "b": b, "again": a}
        assert box.objects(objects) == objects
        assert_balanced("objects", lambda: box.objects(objects), objects, a, b)

        expected = {"k": ["v"], "a": ["1", "2"], "d": ["nil"], "e": ["1.5"]}
        assert box.many([1, 2], {"k": ["v"]}, a, None, 1.5) == expected
        words = {"k": ["v"]}
        assert_balanced("many", lambda: box.many([1, 2], words, a, None, 1.5), a, words, words["k"])

        gone = weakref.ref(a)
        box.keep(objects)
        assert box.kept_keys() == ["a", "again", "b"]
        del a, objects
        assert gone() is not None, "the object did not keep the values it took out of the dict"
        box.keep({"b": b})
        assert gone() is None, "values that were replaced are still alive"
        gone = weakref.ref(b)
        del b
        del box
        assert gone() is None, "kept values outlived the object"
        """)
    }

    func test_python_structures_built_in_swift() throws {
        try initPy()
        runPython("""
        box = ContainerTestClass()
        a = Probe()
        count = sys.getrefcount(a)
        built = box.build(a, 6)
        assert built["first"] is a
        assert built["rows"] == [(i, f"row {i}", a) for i in range(6)]
        assert built["by_name"] == {f"row {i}": [a, a] for i in range(6)}
        assert sys.getrefcount(a) == count + 1 + 6 + 12, "one reference per place the structure holds the object"
        assert box.digest(built) == [f"{i}:row {i}" for i in range(6)] + ["names:6"]
        assert_balanced("digest", lambda: box.digest(built), a, built, built["rows"], built["by_name"])
        del built
        assert sys.getrefcount(a) == count, "the structure is gone but its references are not"

        assert_balanced("build", lambda: box.build(a, 6), a)
        assert_no_growth("build and digest", lambda: box.digest(box.build(a, 6)), loops=500)
        """)
    }

    func test_conversion_that_fails_deep_inside_leaves_everything_as_it_was() throws {
        try initPy()
        runPython("""
        box = ContainerTestClass()
        big = 2**40 + 61
        text = "text nobody else holds " + str(big)
        broken = {text: [[big, big], [big, text]], text + "2": [[big]]}
        assert box.strict_table({text: [[1, 2], [3]]}) == 6
        assert_raises("str where an int belongs", TypeError, lambda: box.strict_table(broken))
        assert_raises("list where a dict belongs", TypeError, lambda: box.strict_table([broken]))
        assert_raises("int where a list belongs", TypeError, lambda: box.strict_table({text: [big]}))
        assert_balanced("failing deep inside", lambda: swallow(lambda: box.strict_table(broken)), broken, text, big, box)
        assert_no_growth("failing deep inside", lambda: swallow(lambda: box.strict_table(broken)))
        assert_raises("records", TypeError, lambda: box.records([{text: {text: [1.5, text]}}]))
        assert_no_growth("failing records", lambda: swallow(lambda: box.records([{text: {text: [1.5, text]}}])))
        """)
    }
}

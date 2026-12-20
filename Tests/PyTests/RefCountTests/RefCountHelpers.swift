//
//  RefCountHelpers.swift
//  PySwiftKit
//

import XCTest
@preconcurrency import CPython
@testable import PySwiftKit
@testable import PySerializing

/// Spare references a watched object carries while a test runs, so that an
/// over-release shows up as a wrong count instead of freeing the object.
let spareRefs = 64

/// A new `object()`: mortal, and nothing else in the interpreter refers to it.
func makeProbe() -> PyPointer {
    let type = UnsafeMutableRawPointer(PyTypePointer.PyBaseObject).assumingMemoryBound(to: PyObject.self)
    return PyObject_CallNoArgs(type)!
}

/// Fails unless `body` leaves `object` with `expected` more references than it had.
///
/// If the count ends up lower than expected it is put back, so the caller's
/// own reference is still good and the test fails on the number, not on a crash.
func XCTAssertRefCount(
    _ object: PyPointer,
    changesBy expected: Int = 0,
    _ what: String = "",
    file: StaticString = #filePath,
    line: UInt = #line,
    _ body: () throws -> Void
) rethrows {
    for _ in 0..<spareRefs { Py_IncRef(object) }
    let before = Py_REFCNT(object)
    defer { for _ in 0..<spareRefs { Py_DecRef(object) } }
    try body()
    let delta = Py_REFCNT(object) - before
    if delta < expected {
        for _ in 0..<(expected - delta) { Py_IncRef(object) }
    }
    XCTAssertEqual(delta, expected, "reference count moved by \(delta), expected \(expected). \(what)", file: file, line: line)
}

/// Fails unless `object` is a live object that only the caller refers to, then releases it.
func XCTAssertSoleOwner(
    _ object: PyPointer?,
    _ what: String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    guard let object else {
        XCTFail("no object was returned. \(what)", file: file, line: line)
        PyErr_Clear()
        return
    }
    XCTAssertEqual(Py_REFCNT(object), 1, "a new object should have exactly one reference. \(what)", file: file, line: line)
    Py_DecRef(object)
}

/// Fails if a Python error is pending, and clears it.
func XCTAssertNoPyError(_ what: String = "", file: StaticString = #filePath, line: UInt = #line) {
    if PyErr_Occurred() != nil {
        XCTFail("a Python error is pending: \(takePyErrorText()). \(what)", file: file, line: line)
    }
}

/// Drops the last Python error that was printed or kept for re-raising, and
/// with it the objects that error refers to.
func forgetLastPyError() {
    PyErr_Clear()
    PyErrorNote.clear()
    for name in ["last_exc", "last_value", "last_traceback", "last_type"] {
        PySys_SetObject(name, .None)
    }
}

/// The pending Python error as text (with its traceback), clearing it.
func takePyErrorText() -> String {
    guard let exception = PyErr_GetRaisedException() else { return "<no Python error>" }
    defer { Py_DecRef(exception) }
    var text = "<unprintable Python error>"
    if let traceback = PyImport_ImportModule("traceback") {
        if let formatted = PyObject_CallMethod_OneArg(traceback, "format_exception", exception) {
            if let lines = try? [String].casted(from: formatted) {
                text = lines.joined()
            }
            Py_DecRef(formatted)
        }
        Py_DecRef(traceback)
    }
    PyErr_Clear()
    return text
}

/// `object.name(arg)`, as a new reference or nil with a Python error pending.
func PyObject_CallMethod_OneArg(_ object: PyPointer, _ name: String, _ arg: PyPointer) -> PyPointer? {
    guard let pyName = name.withCString(PyUnicode_FromString) else { return nil }
    defer { Py_DecRef(pyName) }
    return PyObject_CallMethodOneArg(object, pyName, arg)
}

/// Code every Python snippet starts with.
private let pythonPrelude = """
import sys, gc, weakref
import pyswiftwrapper
from pyswiftwrapper import RefCountTestClass, ThrowingInitTestClass, GraphNodeTestClass, ContainerTestClass
from pyswiftwrapper import SequenceTestClass, ClosureTestClass, NumericTestClass
from pyswiftwrapper import PointerInitTestClass, OptionalPointerInitTestClass, ThrowingPointerInitTestClass
import pyswiftmainactor
from pyswiftmainactor import MainActorMethodTestClass, MainActorSlotTestClass
import asyncio
from pyswiftwrapper import AsyncTestClass, AsyncCountdownTestClass, AsyncDefaultsTestClass
from pyswiftmainactor import MainActorAsyncTestClass

class Probe:
    \"\"\"A plain object that can be weakly referenced and counted.\"\"\"

def swallow(call):
    \"\"\"`call()`, ignoring any exception it raises.\"\"\"
    try:
        call()
    except Exception:
        pass

def assert_balanced(what, call, *watched, loops=40):
    \"\"\"`call()` run `loops` times must leave every watched object's count where it was.\"\"\"
    call()  # once before counting: the first error an API prints stays in sys.last_exc
    keep = [[o] * (loops * 4) for o in watched]
    before = [sys.getrefcount(o) for o in watched]
    for _ in range(loops):
        call()
    after = [sys.getrefcount(o) for o in watched]
    del keep
    drift = [b - a for a, b in zip(before, after)]
    assert not any(drift), f"{what}: reference counts moved by {drift} over {loops} calls"

def assert_no_growth(what, call, loops=2000, slack=64):
    \"\"\"`call()` run `loops` times must not leave allocated blocks behind.\"\"\"
    call(); gc.collect()
    rounds = []
    # A leak leaves blocks behind in every round, as many as there were calls.
    # A round can also end a few dozen blocks up for no fault of `call`'s
    # (Python's own caches, most of all after an error was printed), so a
    # round over the slack is run again before it counts.
    for _ in range(3):
        before = sys.getallocatedblocks()
        for _ in range(loops):
            call()
        gc.collect()
        rounds.append(sys.getallocatedblocks() - before)
        if rounds[-1] < slack:
            return
    assert False, f"{what}: {min(rounds)} blocks still allocated after {loops} calls (three rounds: {rounds})"

async def settled(what, done, seconds=5.0):
    \"\"\"Waits until `done()` is true: for what a Swift task does after Python stopped waiting for it.\"\"\"
    waited = 0.0
    while not done():
        assert waited < seconds, f"{what}: still not so after {seconds} seconds"
        await asyncio.sleep(0.002)
        waited += 0.002

async def assert_balanced_async(what, make, *watched, loops=40):
    \"\"\"`await make()` run `loops` times must leave every watched object's count where it was.\"\"\"
    await make()
    keep = [[o] * (loops * 4) for o in watched]
    before = [sys.getrefcount(o) for o in watched]
    for _ in range(loops):
        await make()
    after = [sys.getrefcount(o) for o in watched]
    del keep
    drift = [b - a for a, b in zip(before, after)]
    assert not any(drift), f"{what}: reference counts moved by {drift} over {loops} awaits"

async def assert_no_growth_async(what, make, loops=400, slack=64):
    \"\"\"`await make()` run `loops` times must not leave allocated blocks behind.\"\"\"
    await make(); gc.collect()
    rounds = []
    for _ in range(3):
        before = sys.getallocatedblocks()
        for _ in range(loops):
            await make()
        gc.collect()
        rounds.append(sys.getallocatedblocks() - before)
        if rounds[-1] < slack:
            return
    assert False, f"{what}: {min(rounds)} blocks still allocated after {loops} awaits (three rounds: {rounds})"

async def assert_raises_async(what, kind, make, *contains):
    \"\"\"`await make()` must raise `kind` (a class or its name) with every `contains` in its message.\"\"\"
    try:
        await make()
    except BaseException as error:
        name = type(error).__name__
        wanted = kind if isinstance(kind, str) else kind.__name__
        assert name == wanted, f"{what}: raised {name}({error}) instead of {wanted}"
        for part in contains:
            assert part in str(error), f"{what}: {name} message {str(error)!r} lacks {part!r}"
        return error
    raise AssertionError(f"{what}: nothing was raised")

def assert_raises(what, kind, call, *contains):
    \"\"\"`call()` must raise `kind` (a class or its name) with every `contains` in its message.\"\"\"
    try:
        call()
    except BaseException as error:
        name = type(error).__name__
        wanted = kind if isinstance(kind, str) else kind.__name__
        assert name == wanted, f"{what}: raised {name}({error}) instead of {wanted}"
        for part in contains:
            assert part in str(error), f"{what}: {name} message {str(error)!r} lacks {part!r}"
        return error
    raise AssertionError(f"{what}: nothing was raised")

"""

/// Runs Python `source` (after the shared prelude) and fails the test if it raises.
///
/// `names` are put in the snippet's globals. Takes the GIL itself.
@MainActor
func runPython(
    _ source: String,
    _ names: [String: PyPointer] = [:],
    file: StaticString = #filePath,
    line: UInt = #line
) {
    if let failure = evalPython(source, names) {
        XCTFail(failure, file: file, line: line)
    }
}

/// Runs Python `source` on a thread of its own, while the main actor stays
/// free: what a main-actor `async` function needs to be awaited by Python.
@MainActor
func runPythonOffMain(
    _ source: String,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    let failure: String? = await withCheckedContinuation { continuation in
        let thread = Thread {
            continuation.resume(returning: evalPython(source))
        }
        // Python recurses deeper than a secondary thread's default stack allows.
        thread.stackSize = 8 << 20
        thread.start()
    }
    if let failure {
        XCTFail(failure, file: file, line: line)
    }
}

/// Runs Python `source` (after the shared prelude) on the calling thread.
/// Returns what went wrong, or `nil`. Takes the GIL itself.
func evalPython(_ source: String, _ names: [String: PyPointer] = [:]) -> String? {
    let gil = PyGILState_Ensure()
    defer { PyGILState_Release(gil) }

    let globals = PyDict_New()!
    defer { Py_DecRef(globals) }
    PyDict_SetItemString(globals, "__builtins__", PyEval_GetBuiltins())
    for (name, value) in names {
        PyDict_SetItemString(globals, name, value)
    }
    // optimize: 0, whatever the interpreter runs with: these snippets are made of `assert`s.
    guard let code = Py_CompileStringExFlags(pythonPrelude + source, "<test>", Py_file_input, nil, 0) else {
        return "Python snippet does not compile:\n\(takePyErrorText())"
    }
    defer { Py_DecRef(code) }
    // The prelude's functions refer back to `globals`: empty it afterwards, or
    // everything the snippet made would live on until the next collection.
    defer { PyDict_Clear(globals) }
    guard let result = PyEval_EvalCode(code, globals, globals) else {
        return "Python snippet failed:\n\(takePyErrorText())"
    }
    Py_DecRef(result)
    return nil
}

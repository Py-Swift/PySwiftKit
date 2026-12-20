//
//  InitPython.swift
//  PySwiftKit
//
import XCTest
import CPython
@preconcurrency import PySwiftKit

func PyStatus_Exception(_ status: PyStatus) -> Bool {
    PyStatus_Exception(status) == 1
}


/// The standard library inside the Python framework the tests are linked
/// with, if that framework has one.
///
/// A standard library of another patch release is not good enough: its
/// extension modules are built for their own Python, and the ones that need
/// something this Python does not export fail to load (`array`, and with it
/// `socket` and `asyncio`, between 3.13.11 and 3.13.15).
private var linkedPythonStdlib: URL? {
    var info = Dl_info()
    guard
        let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "Py_Initialize"),  // RTLD_DEFAULT
        dladdr(symbol, &info) != 0,
        let image = info.dli_fname
    else { return nil }
    let stdlib = URL(fileURLWithPath: String(cString: image))
        .resolvingSymlinksInPath()
        .deletingLastPathComponent()
        .appendingPathComponent("lib/python3.13", isDirectory: true)
    guard FileManager.default.fileExists(atPath: stdlib.appendingPathComponent("lib-dynload").path) else { return nil }
    return stdlib
}

var pystdlib: URL {
    //Bundle.module.url(forResource: "python3.13", withExtension: nil)!
    linkedPythonStdlib ?? .init(fileURLWithPath: "/Library/Frameworks/Python.framework/Versions/3.13/lib/python3.13")
}

@MainActor private var pythonIsRunning = false

@MainActor
func initPython() {
    if pythonIsRunning { return }
    pythonIsRunning.toggle()
    //    let resourcePath = "/Users/musicmaker/Library/Mobile Documents/com~apple~CloudDocs/Projects/xcode_projects/touchBay_files/touchBay/touchBay"
    let resourcePath: String
    if #available(macOS 13, iOS 16, *) {
        resourcePath = pystdlib.path()
    } else {
        resourcePath = pystdlib.path
    }
    print(resourcePath)
    var config: PyConfig = .init()
    print("Configuring isolated Python for Testing...")
    PyConfig_InitIsolatedConfig(&config)
    
    // Configure the Python interpreter:
    // Run at optimization level 1
    // (remove assertions, set __debug__ to False)
    config.optimization_level = 1
    // Don't buffer stdio. We want output to appears in the log immediately
    config.buffered_stdio = 0
    // Don't write bytecode; we can't modify the app bundle
    // after it has been signed.
    config.write_bytecode = 0
    // Isolated apps need to set the full PYTHONPATH manually.
    config.module_search_paths_set = 1
    
    var status: PyStatus
    
    let python_home = "\(resourcePath)"
    
    var wtmp_str = Py_DecodeLocale(python_home, nil)
    
    var config_home: UnsafeMutablePointer<wchar_t>!// = config.home
    
    status = PyConfig_SetString(&config, &config_home, wtmp_str)
    
    PyMem_RawFree(wtmp_str)
    
    config.home = config_home
    
    status = PyConfig_Read(&config)
    
    print("PYTHONPATH:")
    
    let path = "\(resourcePath)"
    //let path = "\(resourcePath)/"
    
    print("- \(path)")
    wtmp_str = Py_DecodeLocale(path, nil)
    status = PyWideStringList_Append(&config.module_search_paths, wtmp_str)
    
    PyMem_RawFree(wtmp_str)
    
    
    let dyn_path = "\(path)lib-dynload"
    print(" - \(dyn_path)")
    wtmp_str = Py_DecodeLocale(dyn_path, nil)
    status = PyWideStringList_Append(&config.module_search_paths, wtmp_str)
    if PyStatus_Exception(status) {
        //crash_dialog("Unable to set PYTHONHOME: \(status.error)")
        PyConfig_Clear(&config)
        Py_ExitStatusException(status)
    }
    PyMem_RawFree(wtmp_str)
    //PyImport_AppendInittab(makeCString(from: "fib"), PyInitFib)
    
    //PyErr_Print()
    PyImport_AppendInittab(makeCString(from: "pyswiftwrapper"), PySwiftTesterModule.py_init)
    PyImport_AppendInittab(makeCString(from: "pyswiftmainactor"), MainActorTesterModule.py_init)
    
    //let new_obj = NewPyObject(name: "fib", cls: Int.self, _methods: FibMethods)
    print("Initializing Python runtime...")
    status = Py_InitializeFromConfig(&config)
    
    PyEval_SaveThread()
}

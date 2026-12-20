# PySwiftKit

![Swift](https://img.shields.io/badge/Swift-5.0+-orange.svg)
![Python](https://img.shields.io/badge/Python-3.13+-blue.svg)
![Platform](https://img.shields.io/badge/platform-iOS%20%7C%20macOS-lightgrey.svg)
![License](https://img.shields.io/badge/license-MIT-green.svg)

PySwiftKit is a powerful Swift Package Manager library for **bidirectional Python-Swift interoperability**. It uses Swift macros to generate Python C API bindings, enabling seamless communication between Swift and Python code.

## ✨ Features

- **🔄 Bidirectional Binding** - Call Swift from Python and Python from Swift
- **🎯 Swift Macros** - Automatic binding generation with `@PyClass`, `@PyModule`, `@PyMethod`
- **🔀 Type Conversion** - Automatic marshalling of common types (Int, String, Array, Dictionary, etc.)
- **⚡ Performance** - Direct C API integration with efficient GIL management
- **⏳ Async** - Python awaits `async` Swift methods, and Swift awaits Python coroutines
- **🛡️ Type Safety** - Full Swift type system support with generic conversions
- **📱 iOS & macOS** - Support for iOS 13+ and macOS 11+
- **🐍 Python 3.13** - Compatible with the latest Python version

## 📦 Installation

### Swift Package Manager

Add PySwiftKit to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/Py-Swift/PySwiftKit", from: "313.1.1")
]
```

### Requirements

- **Swift**: 5.0+ (Swift 6.0 tools)
- **Python**: 3.13+
- **Platforms**: iOS 13+, macOS 11+

## 🚀 Quick Start

### Hello World Example

**Swift Code:**

```swift
import PySwiftWrapper

@PyClass
class HelloWorld {
    @PyInit
    init() {}
    
    @PyMethod
    func sendString(text: String) {
        print("Swift received: \(text)")
    }
}

@PyModule
struct HelloWorldModule: PyModuleProtocol {
    static var py_classes: [any (PyClassProtocol & AnyObject).Type] = [
        HelloWorld.self
    ]
}
```

**Python Usage:**

```python
from hello_world import HelloWorld

hw = HelloWorld()
hw.send_string("Hello from Python!")
# Output: Swift received: Hello from Python!
```

### Device Info Example (iOS)

**Swift Code:**

```swift
import UIKit
import PySwiftWrapper

@PyClass
class DeviceInfo {
    @PyInit
    init() {}
    
    @PyMethod
    func getDeviceName() -> String {
        return UIDevice.current.name
    }
    
    @PyMethod
    func getSystemVersion() -> String {
        return UIDevice.current.systemVersion
    }
    
    @PyMethod
    func getAllInfo() -> [String: String] {
        return [
            "name": UIDevice.current.name,
            "model": UIDevice.current.model,
            "system": UIDevice.current.systemName,
            "version": UIDevice.current.systemVersion
        ]
    }
}

@PyModule
struct DeviceInfoModule: PyModuleProtocol {
    static var py_classes: [any (PyClassProtocol & AnyObject).Type] = [
        DeviceInfo.self
    ]
}
```

**Python Usage:**

```python
from device_info import DeviceInfo

device = DeviceInfo()

# Get individual properties
print(f"Device: {device.get_device_name()}")
print(f"iOS Version: {device.get_system_version()}")

# Get all information
info = device.get_all_info()
for key, value in info.items():
    print(f"{key}: {value}")
```

### Callbacks from Swift to Python

**Swift Code:**

```swift
@PyClass
class HelloWorld {
    var _callback: PyPointer
    
    @PyInit
    init(callback: PyPointer) {
        // Arguments are borrowed: take a reference to keep one.
        _callback = callback.newRef
    }
    
    deinit {
        _callback.decRef()
    }
    
    @PyMethod
    func sendString(text: String) {
        callback(text + " World")
    }
    
    @PyCall
    func callback(text: String)
}
```

**Python Usage:**

```python
from hello_world import HelloWorld

def my_callback(text: str):
    print(f"Callback received: {text}")

hw = HelloWorld(my_callback)
hw.send_string("Hello")
# Output: Callback received: Hello World

# Or with lambda
hw = HelloWorld(lambda text: print(text))
hw.send_string("Hello")
```

### Errors

When Swift throws, Python gets an exception it can catch, with a message that says what went wrong:

```python
try:
    device.set_volume("loud")        # func set_volume(_ level: Int)
except TypeError as error:
    print(error)                     # expected int, got str

try:
    device.connect()                 # throws NetworkError.timeout(seconds: 30)
except Exception as error:
    print(type(error).__name__, error)   # SwiftError NetworkError.timeout(seconds: 30)
```

| Swift throws | Python gets |
|---|---|
| a value of the wrong type in an argument, property or callback result | `TypeError: expected <type>, got <type>` |
| a `PyStandardException` case | that Python exception (`.valueError` → `ValueError`) |
| a type conforming to `PyException` | the class its `pyException()` returns |
| any other `Error` | `SwiftError`, with `errorDescription`, the `NSError` description, the `description`, or the value spelled out |
| an error from a `@PyCall` whose Python function raised | the exception the Python function raised, unchanged |

To choose the message yourself, set it before throwing:

```swift
PyStandardException.valueError.setException("volume must be between 0 and 100")
throw PyStandardException.valueError
```

### Raw Python objects

`PyPointer` arguments are borrowed for the length of the call, and a `PyPointer` a method returns is handed over to Python. Keep one with `newRef`, let go of it with `decRef()`:

```swift
@PyMethod
func remember(_ obj: PyPointer) { kept = obj.newRef }

@PyMethod
func recall() -> PyPointer { kept.newRef }
```

A stored `@PyProperty` of type `PyPointer` owns its value: assigning from Python takes a reference and releases the previous one, so release the last one in `deinit`.

### Async

Mark a `@PyMethod` or `@PyFunction` `async` and Python awaits it:

```swift
@PyClass
final class Downloader: @unchecked Sendable {

    @PyInit
    init() {}

    @PyMethod
    func fetch(url: String) async throws -> String {
        let (data, _) = try await URLSession.shared.data(from: URL(string: url)!)
        return String(decoding: data, as: UTF8.self)
    }
}
```

```python
import asyncio

async def main():
    downloader = Downloader()
    page = await downloader.fetch("https://example.com")
    pages = await asyncio.gather(*(downloader.fetch(url) for url in urls))
    page = await asyncio.wait_for(downloader.fetch(slow_url), timeout=5)

asyncio.run(main())
```

Calling the method returns a coroutine, as calling an `async def` function does. It can be awaited, given to `asyncio.create_task()`, `gather()`, `wait_for()` or `asyncio.run()`, cancelled and closed.

| | |
|---|---|
| Arguments | Converted when the method is called, so a wrong argument raises there, before anything is awaited. |
| Start | The Swift function starts when the coroutine is first awaited, in a Swift task. Python's event loop keeps running while it works. |
| Result and errors | What the function returns is what `await` gives. What it throws is what `await` raises, by the same rules as [Errors](#errors). |
| Cancellation | Cancelling the Python task, or a timeout, cancels the Swift task (`Task.isCancelled`, `CancellationError`). Python does not wait for Swift to stop. |
| Never awaited | The Swift function does not run, and Python warns `coroutine '…' was never awaited`. |

The Swift function runs without the GIL. Take it for anything that touches a Python object:

```swift
@PyMethod
func store(_ item: PyPointer) async throws {
    try await database.open()
    let gil = PyGILState_Ensure()
    items.append(item.newRef)
    PyGILState_Release(gil)
}
```

`PyPointer` arguments, and Python functions passed as closures, are kept alive until the Swift function returns. Keep one for longer with `newRef`, as in a sync method.

The methods of a `@MainActor` class run on the main actor. The main thread has to be free to run them, so Python's event loop belongs on another thread, or on a loop that is driven by the main run loop.

Only `asyncio` event loops are supported.

#### Awaiting Python from Swift

Inside an `async` method, `PyObject_Await` awaits a coroutine, a future or any other Python awaitable:

```swift
@PyMethod
func refresh(_ load: PyPointer) async throws -> Int {
    // load: an awaitable, e.g. the coroutine of an `async def`
    let rows = try await PyObject_Await(load, as: [String].self)
    return rows.count
}
```

```python
count = await model.refresh(load_rows())
```

It runs on the event loop that is awaiting the Swift method. An exception the awaitable raises is thrown as a `PyRaisedException`; if it leaves the Swift method, Python gets the same exception back. Cancelling the Swift task cancels the Python one.

Without `as:` it returns the result as a `PyPointer` that is yours to release. Called from Swift code that Python is not awaiting, it needs the loop: `PyObject_Await(load, loop: loop)`.

#### Awaitable objects and async iterators

With the `.async` base, the object itself can be awaited and used in `async for`. Implement the methods of `PyAsyncProtocol` you need; `PySwiftCoroutine` makes the coroutine from a closure:

```swift
@PyClass(bases: [.async])
final class Ticker: PyAsyncProtocol, @unchecked Sendable {

    private var remaining: Int

    @PyInit
    init(count: Int) { remaining = count }

    // async for tick in Ticker(3): ...
    func __anext__() -> PyPointer? {
        PySwiftCoroutine.next(name: "Ticker.__anext__") { [self] () async throws -> Int? in
            try await Task.sleep(for: .seconds(1))
            let gil = PyGILState_Ensure()
            defer { PyGILState_Release(gil) }
            guard remaining > 0 else { return nil }     // ends the loop
            remaining -= 1
            return remaining
        }
    }

    // count = await Ticker(3)
    func __await__(__self__: PyPointer) -> PyPointer? {
        let count = remaining
        return PySwiftCoroutine.new(name: "Ticker.__await__") { () async throws -> Int in count }
    }
}
```

## 🔄 Type Conversions

PySwiftKit automatically converts between Python and Swift types:

### Numeric Types

| Python Type | Swift Type | Description |
|-------------|------------|-------------|
| `int` | `Int`, `Int32`, `Int16`, `Int8` | Signed integers |
| `int` | `UInt`, `UInt32`, `UInt16`, `UInt8` | Unsigned integers |
| `float` | `Double`, `Float`, `Float16` | Floating-point numbers |

### Collections

| Python Type | Swift Type | Description |
|-------------|------------|-------------|
| `str` | `String` | Unicode strings |
| `bytes` | `Data`, `[UInt8]` | Binary data |
| `list[int]` | `[Int]`, `[UInt8]` | Integer arrays |
| `list[float]` | `[Double]`, `[Float]` | Float arrays |
| `list[str]` | `[String]` | String arrays |
| `dict` | `[String: Any]` | Dictionaries |

### Example

```swift
@PyClass
class TypeConverter {
    @PyMethod
    func processInt(_ value: Int) {
        print("Received: \(value)")
    }
    
    @PyMethod
    func processFloats(_ values: [Double]) {
        print("Floats: \(values)")
    }
    
    @PyMethod
    func processData(_ data: Data) {
        print("Data size: \(data.count)")
    }
}
```

```python
converter = TypeConverter()

converter.process_int(42)
converter.process_floats([3.14, 2.71, 1.41])
converter.process_data(b"Hello, Swift!")
```

## 📚 Architecture

PySwiftKit uses a three-layer architecture:

1. **PySwiftKit** - Low-level Python C API wrappers
2. **PySerializing** - Type conversion protocols (`PySerialize`/`PyDeserialize`)
3. **PySwiftWrapper** - Swift macros for automatic binding generation

### GIL Management

PySwiftKit provides safe GIL (Global Interpreter Lock) management:

```swift
// Explicit GIL acquisition
withGIL {
    // Python C API calls here
}

// Conditional GIL acquisition
withAutoGIL {
    // Only acquires if not already held
}

// Check GIL state
if PyHasGIL() {
    // GIL is held
}
```

## 📖 Documentation

- **[Developer Guide](https://github.com/Py-Swift/PySwiftKit/blob/master/.github/copilot-instructions.md)** - Comprehensive guide for contributors
- **[Wiki](https://py-swift.github.io/wiki/)** - Tutorials and examples
- **[API Reference](https://github.com/Py-Swift/PySwiftKit)** - Full API documentation

## 🎯 Use Cases

- **iOS Apps with Python** - Embed Python scripts in iOS applications
- **Data Science on Apple Platforms** - Use Python data science libraries in Swift apps
- **Hybrid Applications** - Combine Swift's performance with Python's ecosystem
- **Cross-Platform Tools** - Share algorithmic code between Python and Swift
- **Rapid Prototyping** - Prototype in Python, optimize in Swift

## �� Contributing

Contributions are welcome! Please feel free to submit a Pull Request.

## 📄 License

PySwiftKit is released under the MIT License. See [LICENSE](LICENSE) for details.

## 🔗 Links

- **[GitHub](https://github.com/Py-Swift/PySwiftKit)**
- **[Wiki & Tutorials](https://py-swift.github.io/wiki/)**
- **[Issues](https://github.com/Py-Swift/PySwiftKit/issues)**

---

Made with ❤️ by the Py-Swift team

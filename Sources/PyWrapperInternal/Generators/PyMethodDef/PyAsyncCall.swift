//
//  PyAsyncCall.swift
//  PySwiftKit
//

import SwiftSyntax
import SwiftSyntaxBuilder
import PyWrapperInfo

/// The wrapper of an `async` `@PyMethod` or `@PyFunction`.
///
/// Python's call returns at once with a coroutine object; the Swift function
/// runs later, in a task. So nothing may be read from the call's arguments
/// inside the task: they are converted while Python is still calling and
/// handed over in one `PySwiftCoroutine.Captured`, and the task's closure
/// calls the function with what it finds there.
///
/// ```swift
/// let __captured__ = PySwiftCoroutine.Captured((target, try String.casted(from: __arg__)))
/// return PySwiftCoroutine.new(name: "Downloader.fetch") { () async -> PySwiftCoroutine.Value in
///     do {
///         return PySwiftCoroutine.Value(try await __captured__.value.0.fetch(url: __captured__.value.1))
///     } catch {
///         return PySwiftCoroutine.Value(raising: error)
///     }
/// }
/// ```
struct PyAsyncCall {

    /// The coroutine's `__qualname__`.
    let name: String
    /// What is evaluated while Python is calling, in the order it is captured.
    private var captures: [ExprSyntax] = []
    /// The Python objects among the captures. Python only lends them for the
    /// call, so the coroutine keeps its own references until the function is done.
    private var kept: [ExprSyntax] = []
    /// The function's arguments, as the task's closure passes them.
    private var arguments: [Argument] = []
    /// Where the function is called on: the index of the captured instance,
    /// or `nil` for a function of the type itself.
    private var instance: Int?
    /// Converting the arguments can throw, so the wrapper needs its `catch`.
    private(set) var argsThrow = false

    private let type: String
    private let function: FunctionDeclSyntax
    /// The task's closure runs on the main actor, as the function does.
    private let onMainActor: Bool

    private enum Argument {
        /// A converted value, or a Python object, read back from the captures.
        case captured(label: TokenSyntax?, index: Int)
        /// A Swift closure over a Python callable. The closure is made in the
        /// task; only the callable is captured.
        case callable(label: TokenSyntax?, type: FunctionTypeSyntax, name: String, index: Int)
    }

    init(
        target: String,
        f: FunctionDeclSyntax,
        parameters: [FunctionParameterSyntax],
        self_name: TokenSyntax?,
        is_static: Bool,
        module_or_class: Bool,
        kwargs: Kwargs,
        base_type: PyTypeObjectBaseType,
        isolation: PyClass.ActorIsolation
    ) {
        type = target
        function = f
        name = module_or_class ? f.name.text : "\(target).\(f.name.text)"
        onMainActor = f.attributes.contains(where: { $0.isAttribute(label: "MainActor") })
            || (isolation == .mainActor && !f.modifiers.contains(where: { $0.name.text == "nonisolated" }))

        var pyobject = false
        if case .pyobject(_) = base_type { pyobject = true }

        if !pyobject && !is_static && !module_or_class {
            instance = capture("Unmanaged<\(raw: target)>.fromOpaque(__self__.pointee.swift_ptr).takeUnretainedValue()")
        }

        if kwargs == .kw_only {
            if let parameter = parameters.first {
                argsThrow = true
                arguments.append(.captured(
                    label: "kwargs",
                    index: capture("try \(parameter.type.trimmed)(object: __kwargs__)")
                ))
            }
            return
        }

        if pyobject, let self_name {
            arguments.append(.captured(label: self_name, index: keep("__self__")))
        }

        let multi = parameters.count > 1
        for (i, parameter) in parameters.enumerated() {
            // The labels and indexes are the sync wrapper's.
            let unlabeled = parameter.secondName?.trimmed.text == "_"
            let label: TokenSyntax? = unlabeled ? nil : parameter.firstName
            let index: Int? = unlabeled || !multi ? nil : i

            switch getConvertType(parameter.type.trimmed) {
            case .functionType(let functionType):
                arguments.append(.callable(
                    label: label,
                    type: functionType,
                    name: (parameter.secondName ?? parameter.firstName).trimmed.text,
                    index: keep(PyConvertType.raw.expr(index: index, target: nil))
                ))
            case .raw:
                arguments.append(.captured(label: label, index: keep(handleTypes(parameter.type, index))))
            default:
                argsThrow = true
                arguments.append(.captured(
                    label: label,
                    index: capture(handleTypes(parameter.type, index, target: parameter.firstName.text))
                ))
            }
        }
    }

    private mutating func capture(_ expression: ExprSyntax) -> Int {
        captures.append(expression)
        return captures.count - 1
    }

    /// Captures a Python object that the function needs alive.
    private mutating func keep(_ object: ExprSyntax) -> Int {
        kept.append(object)
        return capture(object)
    }

    /// The capture at `index`, as the task's closure reads it.
    private func captured(_ index: Int) -> String {
        captures.count == 1 ? "__captured__.value" : "__captured__.value.\(index)"
    }
}

extension PyAsyncCall {

    /// `let __captured__ = …`, or nothing if the function takes nothing and
    /// is not called on an instance.
    private var capturing: String? {
        guard !captures.isEmpty else { return nil }
        let values = captures.map(\.trimmedDescription)
        let tuple = values.count == 1 ? values[0] : "(\(values.joined(separator: ", ")))"
        return "let __captured__ = PySwiftCoroutine.Captured(\(tuple))"
    }

    /// The call of the Swift function, inside the task's closure.
    private var call: String {
        let callee = if let instance { captured(instance) } else { type }
        let list = arguments.map { argument -> String in
            switch argument {
            case .captured(let label, let index):
                let value = captured(index)
                return if let label { "\(label.trimmed.text): \(value)" } else { value }
            case .callable(let label, let type, let name, _):
                // The closure's tokens carry no spacing of their own.
                let closure = type.pyCallable(target: name).formatted().trimmedDescription
                return if let label { "\(label.trimmed.text): \(closure)" } else { closure }
            }
        }
        let effects = function.throws ? "try await" : "await"
        return "\(effects) \(callee).\(function.name.trimmed.text)(\(list.joined(separator: ", ")))"
    }

    /// The Python callables behind closure arguments, under the names the
    /// closures call them by.
    private var callables: [String] {
        arguments.compactMap { argument in
            if case .callable(_, _, let name, let index) = argument {
                // A pointer is not Sendable, and the closure over it may have to be.
                "nonisolated(unsafe) let _\(name) = \(captured(index))"
            } else { nil }
        }
    }

    /// What the task's closure ends with.
    private var result: String {
        guard
            let returnType = function.signature.returnClause?.type,
            !["Void", "()"].contains(returnType.trimmedDescription)
        else {
            return """
            \(call)
            return PySwiftCoroutine.Value.none
            """
        }
        if returnType.isPyPointer {
            // The function's own reference is handed on; nil is None.
            return "return PySwiftCoroutine.Value(owned: \(call))"
        }
        return "return PySwiftCoroutine.Value(\(call))"
    }

    /// The statements that end the wrapper: capture what was converted, and
    /// return the coroutine.
    var statements: CodeBlockItemListSyntax {
        let keeping = kept.isEmpty ? "" : ", keeping: [\(kept.map(\.trimmedDescription).joined(separator: ", "))]"
        let signature = "\(onMainActor ? "@MainActor " : "")() async -> PySwiftCoroutine.Value in"
        let body = if function.throws {
            """
            do {
            \(result)
            } catch {
            return PySwiftCoroutine.Value(raising: error)
            }
            """
        } else {
            result
        }
        let coroutine = """
        return PySwiftCoroutine.new(name: \(name.makeLiteralSyntax())\(keeping)) { \(signature)
        \((callables + [body]).joined(separator: "\n"))
        }
        """
        return .init {
            if let capturing {
                CodeBlockItemSyntax(stringLiteral: capturing)
            }
            CodeBlockItemSyntax(stringLiteral: coroutine)
        }
    }
}

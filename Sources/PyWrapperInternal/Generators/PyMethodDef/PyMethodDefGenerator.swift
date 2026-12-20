//
//  PyMethodDef.swift
//  PySwiftWrapper
//
//  Created by CodeBuilder on 01/05/2025.
//

// import SwiftSyntaxWrapper
import SwiftSyntax
import SwiftSyntaxBuilder
import PyWrapperInfo

func kwarg_option(f: FunctionDeclSyntax) -> Kwargs {
    if let pymethod = f.getPyMethod {
        switch pymethod.arguments {
        case .argumentList(let argumentList):
            for argument in argumentList {
                guard argument.label?.text == "kwargs" else { continue }
                switch argument.expression.as(ExprSyntaxEnum.self) {
                case .memberAccessExpr(let memberAccess):
                    if let option = Kwargs(rawValue: memberAccess.declName.baseName.text) { return option }
                default: break
                }
            }
        default: break
        }
    }
    
    return .none
}

public struct PyMethodDefGenerator {
    
    let f: FunctionDeclSyntax
    let parameters: [FunctionParameterSyntax]
    let call: FunctionCallExprSyntax
    let ftype: TypeSyntax
    let canThrow: Bool
    let is_static: Bool
    let module_or_class: Bool
    let kwargs: Kwargs
    let base_type: PyTypeObjectBaseType
    let self_name: TokenSyntax?
    /// Set for an `async` function: Python gets a coroutine instead of the result.
    let asyncCall: PyAsyncCall?
    
    public init(target: String, f: FunctionDeclSyntax, module_or_class: Bool = false, base_type: PyTypeObjectBaseType, isolation: PyClass.ActorIsolation = .nonisolated) {
        self.f = f
        let kwargs = kwarg_option(f: f)
        self.kwargs = kwargs
        self.module_or_class = module_or_class
        self.base_type = base_type
        
        var parameters: [FunctionParameterListSyntax.Element] = Array(f.signature.parameterClause.parameters)
        var self_name: TokenSyntax? = nil
        switch base_type {
        case .pyswift(_):
            break
        case .pyobject(_):
            self_name = parameters.first?.firstName
            parameters = .init(parameters.dropFirst())
        case .none:
            break
        }
        
        self.self_name = self_name
        let nargs = parameters.count
        let multi = nargs > 1
        
        self.ftype = switch nargs {
        case 0: "PySwiftFunction".typeSyntax()
        case 1: "PySwiftFunction".typeSyntax()
        default: "PySwiftFunctionFast".typeSyntax()
        }
        
        self.parameters = parameters
        
        canThrow = f.signature.effectSpecifiers?.throwsClause?.throwsSpecifier != nil || parameters.canThrow
        is_static = f.modifiers.contains { mod in
            mod.name.text == "static"
        }
        asyncCall = if f.signature.effectSpecifiers?.asyncSpecifier != nil {
            PyAsyncCall(
                target: target,
                f: f,
                parameters: parameters,
                self_name: self_name,
                is_static: is_static,
                module_or_class: module_or_class,
                kwargs: kwargs,
                base_type: base_type,
                isolation: isolation
            )
        } else {
            nil
        }
        let type: ExprSyntax = target.expr
        let call: ExprSyntaxProtocol = switch base_type {
        case .pyswift(_):
            MemberAccessExprSyntax(
                base: (is_static || module_or_class) ? type : "Unmanaged<\(raw: type)>.fromOpaque(\(raw: "__self__").pointee.swift_ptr).takeUnretainedValue()",
                name: f.name
            )
        case .pyobject(_):
            MemberAccessExprSyntax(
                base: type,
                name: f.name
            )
        case .none:
            MemberAccessExprSyntax(
                base: (is_static || module_or_class) ? type : "Unmanaged<\(raw: type)>.fromOpaque(\(raw: "__self__").pointee.swift_ptr).takeUnretainedValue()",
                name: f.name
            )
        }
        //FunctionParameterSyntax.init(stringLiteral: "").firstName.text
        
        self.call = .init(
            calledExpression: call,
            leftParen: .leftParenToken(),
            arguments: .init {
                switch base_type {
                case .pyobject(_):
                    if kwargs == .kw_only {
                        LabeledExprSyntax(leadingTrivia: .newline, label: "kwargs", colon: .colonToken(), expression: ExprSyntax(stringLiteral: "try .init(object: __kwargs__)"))
                    } else {
                        if let self_name {
                            LabeledExprSyntax(
                                leadingTrivia: .newline,
                                label: self_name,
                                colon: .colonToken(),
                                expression: "__self__".expr
                            )
                        }
                        for (i, parameter) in parameters.lazy.enumerated() {
                            if let s_name = parameter.secondName,
                               s_name.trimmed.text == "_" {
                                LabeledExprSyntax(leadingTrivia: .newline, expression: handleTypes(parameter.type, nil))
                            } else {
                                LabeledExprSyntax(leadingTrivia: .newline,label: parameter.firstName, colon: .colonToken(), expression: handleTypes(
                                    parameter.type,
                                    multi ? i : nil,
                                    target: parameter.firstName.text
                                )
                                )
                            }
                        }
                    }
                default:
                    if kwargs == .kw_only {
                        LabeledExprSyntax(leadingTrivia: .newline, label: "kwargs", colon: .colonToken(), expression: ExprSyntax(stringLiteral: "try .init(object: __kwargs__)"))
                    } else {
                        for (i, parameter) in f.signature.parameterClause.parameters.lazy.enumerated() {
                            if let s_name = parameter.secondName,
                               s_name.trimmed.text == "_" {
                                LabeledExprSyntax(leadingTrivia: .newline, expression: handleTypes(parameter.type, nil))
                            } else {
                                LabeledExprSyntax(leadingTrivia: .newline,label: parameter.firstName, colon: .colonToken(), expression: handleTypes(
                                    parameter.type,
                                    multi ? i : nil,
                                    target: parameter.firstName.text
                                )
                                )
                            }
                        }
                    }
                }
                
            },
            rightParen: nargs > 0 ? .rightParenToken(leadingTrivia: .newline) : .rightParenToken()
        )
        
    }
    
}

extension PyMethodDefGenerator {
    
    fileprivate func _arguments(canThrow: Bool = true) -> LabeledExprListSyntax {
        let count = parameters.count
        let label: TokenSyntax = switch count {
        case 0: "noArgs"
        case 1: "oneArg"
        default: "withArgs"
        }
        
        let closure = PyClossure(
            par_count: count,
            callExpr: call,
            argsThrows: parameters.canThrow,
            funcThrows: f.throws,
            ex_parameters: parameters.enumerated().compactMap({ i, p in
                let many = count > 1
                let ex_label = many ? "__args__[\(i)]" : "__arg__"
                return switch p.type.as(TypeSyntaxEnum.self) {
                case .functionType(_): "let _\((p.secondName ?? p.firstName).text) = \(ex_label)"
                default: nil
                }
            }),
            base_type: base_type
        ).output
    return .init {
        LabeledExprSyntax(leadingTrivia: .newline ,label: label, colon: .colonToken(), expression: f.name.text.makeLiteralSyntax())
        if is_static {
            LabeledExprSyntax(leadingTrivia: .newline ,label: "class_static", colon: .colonToken(), expression: false.makeLiteralSyntax())
        }
        LabeledExprSyntax(leadingTrivia: .newline, label: "ml_meth", colon: .colonToken(), expression: closure)
    }}
    
    fileprivate func methodName(_ count: Int) -> MemberAccessExprSyntax {
        let label: TokenSyntax = switch base_type {
        case .pyobject(_):
            switch count {
            case 0:
                "pyObjectNoArgs"
            case 1:
                "pyObjectOneArg"
            default:
                "pyObjectWithArgs"
            }
        default:
            if module_or_class {
                switch count {
                case 0:
                    "moduleNoArgs"
                case 1:
                    "moduleOneArg"
                default:
                    "moduleWithArgs"
                }
            } else {
                if kwargs == .kw_only {
                    "noArgsKeywords"
                } else {
                    switch count {
                    case 0:
                        is_static ? "staticNoArgs" : "noArgs"
                    case 1:
                        is_static ? "staticOneArg" : "oneArg"
                    default:
                        is_static ? "staticWithArgs" : "withArgs"
                    }
                }
            }
        }
        
        return .init(name: label)
    }
    
    /// The wrapper of an `async` function: the same checks of what Python
    /// sent, then a coroutine in place of the call.
    fileprivate func asyncClosure(_ asyncCall: PyAsyncCall) -> ClosureExprSyntax {
        PyClossure(
            par_count: parameters.count,
            callExpr: call,
            argsThrows: asyncCall.argsThrow,
            no_self: module_or_class || is_static,
            kwargs: kwargs,
            base_type: base_type,
            name: f.name.text,
            asyncCall: asyncCall.statements
        ).output
    }
    
    fileprivate func arguments(canThrow: Bool = true) -> LabeledExprListSyntax {
        let count = parameters.count
        
        let closure = if let asyncCall { asyncClosure(asyncCall) } else { PyClossure(
            par_count: count,
            callExpr: call,
            argsThrows: parameters.canThrow,
            funcThrows: f.throws,
            no_self: module_or_class || is_static,
            return_type: f.signature.returnClause?.type,
            ex_parameters: parameters.enumerated().compactMap({ i, p in
                let many = count > 1
                let ex_label = if kwargs == .kw_only {
                    "__kwargs__"
                } else {
                    many ? "__args__[\(i)]" : "__arg__"
                }
                return switch p.type.as(TypeSyntaxEnum.self) {
                case .functionType(_): "let _\((p.secondName ?? p.firstName).text) = \(ex_label)"
                case .attributedType(let attributedType):
                    switch attributedType.baseType.as(TypeSyntaxEnum.self) {
                    case .functionType(_): "let _\((p.secondName ?? p.firstName).text) = \(ex_label)"
                    default: nil
                    }
                default: nil
                }
            }),
            kwargs: kwarg_option(f: f),
            base_type: base_type,
            name: f.name.text
        ).output }
    return .init {
        LabeledExprSyntax(leadingTrivia: .newline ,label: "name", colon: .colonToken(), expression: f.name.text.makeLiteralSyntax())
        LabeledExprSyntax(leadingTrivia: .newline, label: "ml_meth", colon: .colonToken(), expression: closure)
    }}
    
    public var method: FunctionCallExprSyntax {
        
        return FunctionCallExprSyntax(
            calledExpression: methodName(parameters.count),
            leftParen: .leftParenToken(),
            arguments: arguments(canThrow: canThrow),
            rightParen: .rightParenToken(leadingTrivia: .newline)
        )
    }
}


extension FunctionCallExprSyntax {

}

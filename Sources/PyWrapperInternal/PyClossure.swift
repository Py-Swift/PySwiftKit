//
//  PyClossure.swift
//  PySwiftWrapper
//
//  Created by CodeBuilder on 29/04/2025.
//

// import SwiftSyntaxWrapper
import SwiftSyntax
import PyWrapperInfo

public class PyClossure {
    
    var par_count: Int
    
    var callExpr: FunctionCallExprSyntax
    
    var argsThrows: Bool
    
    var funcThrows: Bool
    
    var no_self: Bool
    
    var return_type: TypeSyntax?
    
    var ex_parameters: [String]
    
    var kwargs: Kwargs
    
    let base_type: PyTypeObjectBaseType
    
    /// The function's name in Python, for the messages of the errors it raises.
    var name: String?
    
    /// For an `async` function: the statements that capture the converted
    /// arguments and return the coroutine, in place of the call.
    var asyncCall: CodeBlockItemListSyntax?
    
    public init(
        par_count: Int,
        callExpr: FunctionCallExprSyntax,
        argsThrows: Bool = true,
        funcThrows: Bool = false,
        no_self: Bool = false,
        return_type: TypeSyntax? = nil,
        ex_parameters: [String] = [],
        kwargs: Kwargs = .none,
        base_type: PyTypeObjectBaseType,
        name: String? = nil,
        asyncCall: CodeBlockItemListSyntax? = nil
    ) {
        self.name = name
        self.asyncCall = asyncCall
        self.par_count = switch base_type {
        case .pyswift(_):
            par_count
        case .pyobject(_):
            par_count //> 0 ? par_count - 1 : 0
        case .none:
            par_count
        }
        self.callExpr = callExpr
        self.argsThrows = argsThrows
        self.funcThrows = funcThrows
        self.no_self = switch base_type {
        case .pyswift(_):
            no_self
        case .pyobject(_):
            false
        case .none:
            no_self
        }
        self.return_type = return_type
        self.ex_parameters = ex_parameters
        self.kwargs = kwargs
        self.base_type = base_type
    }
    
    
}

extension PyClossure {
    
    var extracts_conditions: ConditionElementListSyntax {
        .init {
            switch par_count {
            case 0:
                if !no_self {
                    ConditionElementSyntax(condition: .expression(" let __self__"), trailingTrivia: .space)
                }
            case 1:
                if !no_self {
                    ConditionElementSyntax(condition: .expression(" let __self__"))
                }
                if kwargs == .kw_only {
                    ConditionElementSyntax(condition: .expression(" let __kwargs__"), trailingTrivia: .space)
                } else {
                    if let parameter = ex_parameters.first {
                        ConditionElementSyntax(condition: .expression(parameter.expr), trailingTrivia: .space)
                    } else {
                        ConditionElementSyntax(condition: .expression(" let __arg__"), trailingTrivia: .space)
                    }
                }
            default:
                if !no_self {
                    ConditionElementSyntax(condition: .expression(" let __self__"))
                }
                ConditionElementSyntax(condition: .expression(" let __args__"), trailingTrivia: .space)
                for par in ex_parameters {
                    ConditionElementSyntax(condition: .expression(par.expr), trailingTrivia: .space)
                }
            }
            
        }
    }
    
    /// Python checks the count itself for no-argument and one-argument
    /// functions; with a vector of arguments the function has to.
    var nargs_check: CodeBlockItemSyntax {
        #"""
        guard nargs == \#(raw: par_count) else {
            PyErr_SetString(PyExc_TypeError, "\#(raw: name ?? "function")() takes \#(raw: par_count) arguments (\(nargs) given)")
            return nil
        }
        """#
    }
    
    var extracts: GuardStmtSyntax {
       // .init(conditions: extracts_conditions, elseKeyword: .poundElseToken(leadingTrivia: .newline), body: .init {} )
            .init(conditions: extracts_conditions) {
                "return nil"
            }
    }
}

extension PyClossure {
    private var parameters: ClosureParameterListSyntax {.init {
        switch base_type {
        case .pyobject(_):
            "__self__"
        case .pyswift(_):
            if no_self {
                "_"
            } else {
                "__self__"
            }
        default:
            if no_self {
                "_"
            } else {
                "__self__"
            }
        }
        
        switch par_count {
        case 0: 
            "_"
        case 1:
            if kwargs == .kw_only {
                "_"
                "__kwargs__"
            } else {
                "__arg__"
            }
        default:
            "__args__"
            "nargs"
        }
    }}
    
    private var signature: ClosureSignatureSyntax {
        return .init(parameterClause: .parameterClause(.init(parameters: parameters)), returnClause: .init(type: TypeSyntax.optPyPointer))
    }
    
    /// An `async` function is not called here: its arguments are converted,
    /// and Python gets a coroutine that calls it. What the function throws
    /// is caught in the coroutine, so only the conversions need the `catch`.
    private func asyncStatements(_ asyncCall: CodeBlockItemListSyntax) -> CodeBlockItemListSyntax {
        let body: CodeBlockSyntax = .init {
            if no_self && par_count == 0 {
                
            } else {
                if par_count > 1 {
                    nargs_check
                }
                extracts
            }
            asyncCall
        }
        return .init {
            if argsThrows {
                DoStmtSyntax(
                    body: body,
                    catchClauses: .standardPyCatchClauses
                )
                "return nil"
            } else {
                body.statements
            }
        }
    }
    
    private var statements: CodeBlockItemListSyntax {
        if let asyncCall {
            return asyncStatements(asyncCall)
        }
        let call: ExprSyntaxProtocol = if funcThrows {
            TryExprSyntax(expression: callExpr)
        } else {
            callExpr
        }
        let callSource: ExprSyntax = funcThrows ? "try \(callExpr)" : "\(callExpr)"
        let body: CodeBlockSyntax = .init {
            if no_self && par_count == 0 {
                
            } else {
                if par_count > 1 {
                    nargs_check
                }
                extracts
            }
            if let return_type {
                if return_type.isOptPyPointer {
                    // The method's own reference is handed on; nil is None.
                    "return \(callSource) ?? .None"
                } else if return_type.isPyPointer {
                    ReturnStmtSyntax(expression: call)
                } else {
                    // Optional values convert themselves: nil is None.
                    "return (\(callSource)).pyPointer()"
                }
            } else {
                call
                "return .None"
            }
        }
        return .init {
            
            if argsThrows || funcThrows {
                DoStmtSyntax(
                    body: body,
                    catchClauses: .standardPyCatchClauses
                )
                "return nil"
            } else {
                body.statements
            }
            
        }
    }
    
    public var output: ClosureExprSyntax { .init(signature: signature, statements: statements) }
}

//
//  PyGetSetDefGenerator.swift
//  PySwiftWrapper
//

// import SwiftSyntaxWrapper
import SwiftSyntax
import SwiftSyntaxBuilder


public struct PyGetSetDefGenerator {
    
    let cls: TypeSyntax
    let decl: VariableDeclSyntax
    /// The Swift property's name; the generated getter and setter access it.
    var name: TokenSyntax = ""
    /// The attribute's name in Python: `@PyProperty(name:)` when given, else the Swift name.
    var py_name: String?
    var type: TypeSyntax = .pyPointer
    var read_only: Bool = false
    
    
    init(cls: TypeSyntax, decl: VariableDeclSyntax) {
        self.cls = cls
        self.decl = decl
        read_only = decl.bindingSpecifier.trimmedDescription == "let"
        let arguments = PyPropertyArguments(decl: decl)
        py_name = arguments.name
        
        let bindings = decl.bindings
        if let binding = bindings.first {
            name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier ?? ""
            if let t = binding.typeAnnotation?.type {
                type = t
            }
            if let _ = binding.initializer {
                
            } else if let accessorBlock = binding.accessorBlock {
                switch accessorBlock.accessors  {
                case .accessors(let acclist):
                    read_only = !acclist.contains(where: {
                        switch $0.accessorSpecifier.text {
                        case "set": true
                        case "willSet": true
                        case "didSet": true
                        default: false
                        }
                        //$0.accessorSpecifier.text == "set"
                    })
                case .getter(_):
                    read_only = true
                default:
                    fatalError("PyGetSetDefGenerator.init -> \(self)")
                }
            }
        }
        
        // `readonly: true` only ever takes the setter away: a `let` or a
        // getter-only property stays read-only whatever the argument says.
        if arguments.readonly {
            read_only = true
        }
    }
    
    var cast_cls: ExprSyntax {
        "Unmanaged<\(raw: cls)>.fromOpaque(__self__.pointee.swift_ptr).takeUnretainedValue()"
    }
    
    var get_code: CodeBlockItemListSyntax {
        .init {
            "guard let __self__ else { return nil }"
            ReturnStmtSyntax(
                expression:  MemberAccessExprSyntax(
                    base: cast_cls,
                    name: "\(raw: name).pyPointer()"
                )
            )
        }
    }
    
    var set_code: CodeBlockItemListSyntax {
        .init {
            "guard let __self__, let __arg__ else { return 0 }"
            if type.canThrow {
                
            }
            InfixOperatorExprSyntax(
                leftOperand: MemberAccessExprSyntax(
                    base: cast_cls,
                    name: name
                ),
                operator: "= ".expr,
                rightOperand: handleTypes(type, nil)
            )
            ReturnStmtSyntax(expression: 0.makeLiteralSyntax())
        }
    }
    
    public var output: FunctionCallExprSyntax {
        .init(callee: ".new".expr) {
            LabeledExprSyntax(leadingTrivia: .newline, label: "name", colon: .colonToken(), expression: (py_name ?? name.text).makeLiteralSyntax())
            LabeledExprSyntax(leadingTrivia: .newline, label: "get", colon: .colonToken(), expression: Getter(code: get_code).clossure)
            if !read_only {
                LabeledExprSyntax(leadingTrivia: .newline, label: "set", colon: .colonToken(), expression: Setter(type: type, code: set_code).clossure)
            }
        }.with(\.rightParen, .rightParenToken(leadingTrivia: .newline))
    }
    
    public var arrayElement: ArrayElementSyntax {
        .init(leadingTrivia: .newline, expression: output)
    }
}

/// The arguments of a property's `@PyProperty(name:readonly:)` attribute.
struct PyPropertyArguments {
    
    var name: String?
    var readonly: Bool = false
    
    init(decl: VariableDeclSyntax) {
        for element in decl.attributes {
            guard
                case .attribute(let attribute) = element,
                attribute.isName(text: "PyProperty"),
                case .argumentList(let arguments) = attribute.arguments
            else { continue }
            
            for argument in arguments {
                switch argument.label?.text {
                case "name":
                    // `name: nil` is the default: keep the Swift name.
                    if let string = argument.expression.as(StringLiteralExprSyntax.self) {
                        name = string.representedLiteralValue ?? string.segments.description
                    }
                case "readonly":
                    if let bool = argument.expression.as(BooleanLiteralExprSyntax.self) {
                        readonly = bool.literal.tokenKind == .keyword(.true)
                    }
                default: continue
                }
            }
        }
    }
}

extension PyGetSetDefGenerator {
    struct Getter {
        
        var code: CodeBlockItemListSyntax
        
        var clossure: ClosureExprSyntax {
            .getset_getter {
                code
            }
        }
    }
    
    struct Setter {
        
        var type: TypeSyntax
        var code: CodeBlockItemListSyntax
        
        var clossure: ClosureExprSyntax {
            .getset_setter(newValue: "__arg__") {
                if type.canThrow {
                    DoStmtSyntax(body: .init(statements: code), catchClauses: .standardPyCatchClauses)
                    "return 0"
                } else {
                    code
                }
            }
        }
    }
}

import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// `@State`의 표준 프로퍼티 래퍼 확장을 재현한다.
public struct StateMacro: AccessorMacro, PeerMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingAccessorsOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [AccessorDeclSyntax] {
        guard let binding = declaration.as(VariableDeclSyntax.self)?.bindings.first,
              let pattern = binding.pattern.as(IdentifierPatternSyntax.self)
        else { return [] }
        let storage = "_\(pattern.identifier.trimmedDescription)"
        return [
            "nonmutating get { \(raw: storage).wrappedValue }",
            "nonmutating set { \(raw: storage).wrappedValue = newValue }",
        ]
    }

    public static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let variable = declaration.as(VariableDeclSyntax.self),
              let binding = variable.bindings.first,
              let pattern = binding.pattern.as(IdentifierPatternSyntax.self)
        else { return [] }
        let name = pattern.identifier.trimmedDescription
        let storageName = "_\(name)"
        let modifiers = variable.modifiers.trimmed

        if let type = binding.typeAnnotation?.type {
            let storageType = "State<\(type.trimmed)>"
            let storageInit: String
            if let initializer = binding.initializer {
                storageInit = " = State(initialValue: \(initializer.value.trimmed))"
            } else {
                storageInit = " = State(initialValue: nil)"
            }
            return [
                "\(modifiers) var \(raw: storageName): \(raw: storageType)\(raw: storageInit)",
                "\(modifiers) var $\(raw: name): Binding<\(type.trimmed)> { Binding(get: { \(raw: storageName).wrappedValue }, set: { \(raw: storageName).wrappedValue = $0 }) }",
            ]
        }
        // 타입 어노테이션이 없으면 초기값으로 타입을 추론한다($ 프로젝션은 생략).
        guard let initializer = binding.initializer else { return [] }
        return [
            "\(modifiers) var \(raw: storageName) = State(initialValue: \(initializer.value.trimmed))",
        ]
    }
}

/// `@Binding`의 표준 프로퍼티 래퍼 확장을 재현한다.
public struct BindingMacro: AccessorMacro, PeerMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingAccessorsOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [AccessorDeclSyntax] {
        guard let binding = declaration.as(VariableDeclSyntax.self)?.bindings.first,
              let pattern = binding.pattern.as(IdentifierPatternSyntax.self),
              let type = binding.typeAnnotation?.type
        else { return [] }
        let storage = "_\(pattern.identifier.trimmedDescription)"
        return [
            "nonmutating get { \(raw: storage).wrappedValue }",
            "nonmutating set { \(raw: storage).wrappedValue = newValue }",
        ]
    }

    public static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let variable = declaration.as(VariableDeclSyntax.self),
              let binding = variable.bindings.first,
              let pattern = binding.pattern.as(IdentifierPatternSyntax.self),
              let type = binding.typeAnnotation?.type
        else { return [] }
        let name = pattern.identifier.trimmedDescription
        let modifiers = variable.modifiers.trimmed
        return [
            "\(modifiers) var _\(raw: name): Binding<\(type.trimmed)>",
            "\(modifiers) var $\(raw: name): Binding<\(type.trimmed)> { _\(raw: name) }",
        ]
    }
}

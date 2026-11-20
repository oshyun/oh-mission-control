import SwiftSyntax
@_spi(PluginMessage) import SwiftCompilerPluginMessageHandling
import SwiftSyntaxMacros

public enum SwiftUIMacrosRegistry {
    public static let providingMacros: [any Macro.Type] = [
        StateMacro.self,
        BindingMacro.self,
    ]
}

/// swift-syntax의 `CompilerPlugin` 엔트리를 직접 재현한다(모듈 이름 충돌 회피).
@main
struct SwiftUIMacrosPlugin {
    static func main() throws {
        let connection = try StandardIOMessageConnection()
        let impl = CompilerPluginMessageListener(
            connection: connection,
            provider: RegistryProvider()
        )
        try impl.main()
    }
}

struct RegistryError: Error, CustomStringConvertible {
    var description: String
}

struct RegistryProvider: PluginProvider {
    func resolveMacro(moduleName: String, typeName: String) throws -> any Macro.Type {
        let qualified = "\(moduleName).\(typeName)"
        for type in SwiftUIMacrosRegistry.providingMacros {
            if String(reflecting: type) == qualified {
                return type
            }
        }
        throw RegistryError(description: "macro \(qualified) not found")
    }
}

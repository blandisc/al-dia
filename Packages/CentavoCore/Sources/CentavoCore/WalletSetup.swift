import Foundation

/// Shortcuts has no public signal for installation or activation. The two guides
/// describe the controls to look for, even if the other layout appears.
public enum WalletSetup {
    public static func activation(libraryFirst: Bool) -> LocalizedStringResource {
        if libraryFirst {
            return "Activa el atajo en Biblioteca › Automatización. Si falta el interruptor, toca la flecha junto a Wallet en el atajo. Deja «Notificar» apagado."
        }
        return "En el atajo, activa la automatización con la flecha junto a Wallet. Si falta, ve a Biblioteca › Automatización. Deja «Notificar» apagado."
    }

    public static var usesLibrary: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0))
    }

    public static let steps: [LocalizedStringResource] = [
        "Toca «Agregar a Atajos» y elige Atajos. Si falta, busca en «Más».",
        "Toca «Agregar atajo». «Reemplazar» sobrescribe tu copia.",
        activation(libraryFirst: usesLibrary),
        "Paga con Apple Pay. Si te pide permiso, toca «Permitir». Revisa Hoy en Spendiem.",
    ]

    public static let coverage: LocalizedStringResource = "En iOS 27, las compras que Wallet te avisa, en línea o acercando el teléfono. En iOS 26, solo al acercarlo. Lo que falte y el efectivo, con +."
    public static let noArrival: LocalizedStringResource = "No llega nada"
    public static let firstCheck: LocalizedStringResource = "Si hay un pendiente en Hoy, toca «Anotar» en vez de «+»."
    public static let permissions: LocalizedStringResource = "Si falla con el iPhone bloqueado, revisa «Permitir al estar bloqueado» en los detalles del atajo."
    public static let unlock: LocalizedStringResource = "Tras reiniciar, desbloquea el iPhone y abre Spendiem. Si pagaste con el reloj, prueba con el iPhone la próxima vez."
    public static let missingApp: LocalizedStringResource = "Si borraste Atajos, reinstala la app de Apple desde App Store y ábrela."
    public static let notifications: LocalizedStringResource = "En Ajustes › Notificaciones › Wallet, permite los avisos. Si tu banco no manda uno al iPhone por esa compra, anótala con «+»."
    public static let manual: LocalizedStringResource = "En Atajos › Automatización, revisa tus tarjetas, todas las categorías y «Ejecutar de inmediato». En «Registrar gasto», conecta Importe y Comercio."
    public static let wiring: LocalizedStringResource = "En «Registrar aviso de Wallet», el primer campo debe decir «Notificación» y Comercio debe decir «Subtítulo»."

    public static func checks(usesNotices: Bool) -> [LocalizedStringResource] {
        let specific = usesNotices
            ? [activation(libraryFirst: usesLibrary), notifications, permissions, wiring]
            : [manual, permissions]
        return [firstCheck] + specific + [unlock, missingApp]
    }
}

import Foundation

/// One order for the index, search ties, “Next” and the launch argument.
public enum GuideGroup: String, CaseIterable, Sendable {
    case gastar, anotar, corregir, ver, cobros, monedas, fuera, datos, trucos

    public var title: LocalizedStringResource {
        switch self {
        case .gastar: "Saber cuánto puedo gastar"
        case .anotar: "Anotar un gasto"
        case .corregir: "Corregir algo"
        case .ver: "Ver en qué se me va"
        case .cobros: "Lo que se cobra cada mes"
        case .monedas: "Tarjetas, categorías y monedas"
        case .fuera: "Verlo sin abrir la app"
        case .datos: "Cuidar mis datos"
        case .trucos: "Trucos"
        }
    }

    public var topics: [GuideTopic] { GuideTopic.allCases.filter { $0.lesson.group == self } }
    public var preview: GuideTopic? {
        switch self {
        case .gastar: .hoy
        case .anotar: nil
        case .corregir: .borrar
        case .ver: .categorias
        case .cobros: .cobro
        case .monedas: .tarjetas
        case .fuera: .widget
        case .datos: .respaldo
        case .trucos: .dedo
        }
    }
}

public enum GuideDestination: String, Sendable {
    case home, calendar, search, expense, wallet, budget, charges, catalogs, settings, backup
    case siri, homeScreen, lockScreen, actionButton
}

public struct GuideLesson: Sendable {
    public let group: GuideGroup
    public let icon: String
    public let title: LocalizedStringResource
    public let keywords: String
    public let steps: [LocalizedStringResource]
    public let destination: GuideDestination
    public var outside: LocalizedStringResource? = nil
}

public enum GuideTopic: String, CaseIterable, Sendable {
    case hoy, presupuesto, sobra, cuenta
    case wallet, mano, siri, devolucion
    case editar, borrar, nocuenta, repetida, reportar
    case categorias, calendario, meses, buscar
    case cobro, formas, verificar, aviso, juntar, dejar
    case tarjetas, ocultar, moneda
    case widget, bloqueo
    case respaldo, donde, csv
    case dedo, menu, frase, vercomo, nocuentan, lugar, accion

    public var next: Self? {
        let topics = Self.allCases
        guard let i = topics.firstIndex(of: self), i + 1 < topics.count else { return nil }
        let following = topics[i + 1]
        return following == .dedo ? nil : following
    }

    public var lesson: GuideLesson {
        switch self {
        case .hoy:
            GuideLesson(group: .gastar, icon: "dollarsign.circle", title: "¿Cuánto puedo gastar hoy?",
                        keywords: "cifra numero grande diario limite tope rojo pase figure daily limit red over",
                        steps: [
                            "Con un presupuesto ves tu tope de hoy. Sin él, ves lo que llevas en el mes.",
                            "Spendiem aparta tus cobros y reparte el resto por día. Cada gasto que cuenta baja la cifra.",
                            "En rojo ves por cuánto te pasaste.",
                        ], destination: .home)
        case .presupuesto:
            GuideLesson(group: .gastar, icon: "target", title: "Poner o cambiar mi presupuesto",
                        keywords: "mensual mes limite quitar sueldo monthly remove income budget budgeting presupuestos cambiar editar",
                        steps: [
                            "Toca ··· y luego «Presupuesto».",
                            "Escribe lo que quieres gastar en todo el mes.",
                            "Spendiem lo reparte en cada día.",
                        ], destination: .budget)
        case .sobra:
            GuideLesson(group: .gastar, icon: "arrow.right.to.line", title: "¿Y si hoy gasto menos?",
                        keywords: "sobra falta acumula reparte mañana ahorro left over carry spread tomorrow save sobrante arrastrar rollover savings",
                        steps: [
                            "Con un presupuesto y «Se acumula», si gastas $181 de $258, mañana tienes $335.",
                            "«Se reparte» divide lo que sobra entre los días que quedan.",
                            "Lo eliges en ··· › Presupuesto.",
                        ], destination: .budget)
        case .cuenta:
            GuideLesson(group: .gastar, icon: "text.alignleft", title: "¿De dónde sale esa cifra?",
                        keywords: "ver cuenta suma calculo ritmo por que explicacion breakdown math pace why",
                        steps: [
                            "Debajo del mes, toca «ver cuenta».",
                            "Se abre la suma, renglón por renglón.",
                        ], destination: .home)
        case .wallet:
            GuideLesson(group: .anotar, icon: "wallet.pass", title: "Que mis pagos se anoten solos",
                        keywords: "conectar wallet atajos automatizacion apple pay tarjeta automatico solo connect shortcuts automation automatic card applepay configurar vinculacion vincular link set up automaticos automaticamente tarjetas purchases transactions payments pagos no llegan no llega nada notificaciones notifications shortcuts missing permitir permiso bloqueado share sheet",
                        steps: WalletSetup.steps, destination: .wallet)
        case .mano:
            GuideLesson(group: .anotar, icon: "plus", title: "Anotar a mano",
                        keywords: "otro pago agregar nuevo gasto manual billete transferencia add new expense cash transfer registrar apuntar añadir efectivo manualmente log record enter manually",
                        steps: [
                            "Toca + si pagaste en efectivo o el pago no llegó.",
                            "Escribe cuánto y dónde fue.",
                            "Elige la categoría y toca «Guardar».",
                        ], destination: .expense)
        case .siri:
            GuideLesson(group: .anotar, icon: "mic", title: "Decírselo a Siri",
                        keywords: "voz hablar oye siri manos voice speak hey",
                        steps: [
                            "Di «Anotar gasto en Spendiem» y responde.",
                            "O pregunta «¿Cuánto puedo gastar hoy en Spendiem?».",
                        ], destination: .siri, outside: "Se lo dices a Siri, desde cualquier pantalla.")
        case .devolucion:
            GuideLesson(group: .anotar, icon: "arrow.uturn.backward", title: "Me devolvieron dinero",
                        keywords: "devolucion reembolso regreso cancelar compra refund money back return devoluciones regresaron devolvieron reintegro refunds",
                        steps: [
                            "Abre el gasto, o anota uno nuevo con +.",
                            "En «Más detalles», cambia «Tipo» a «Devolución».",
                            "Resta de lo que llevas.",
                        ], destination: .expense)
        case .editar:
            GuideLesson(group: .corregir, icon: "pencil", title: "Cambiar el nombre o la categoría",
                        keywords: "editar comercio recordar renombrar lo que recuerdo edit rename merchant remember cambiar categoria corregir pago modify",
                        steps: [
                            "Toca el pago para abrirlo.",
                            "Cambia lo que quieras y toca «Guardar».",
                            "El próximo pago ahí usará ese nombre y categoría.",
                        ], destination: .home)
        case .borrar:
            GuideLesson(group: .corregir, icon: "trash", title: "Borrar un gasto",
                        keywords: "eliminar quitar deshacer recuperar delete remove undo borrar gastos pago erase payment expense",
                        steps: [
                            "Desliza el pago a la izquierda y toca «Borrar».",
                            "Confirma con «Borrar».",
                            "Puedes tocar «Deshacer» unos segundos.",
                        ], destination: .home)
        case .nocuenta:
            GuideLesson(group: .corregir, icon: "nosign", title: "Que un pago no cuente",
                        keywords: "no cuenta pago de tarjeta traspaso reembolsan prestamo ignorar excluir exclude transfer card payment reimbursed gastos pagos contar ignore reimbursements",
                        steps: [
                            "Mantén el dedo sobre el pago de tu tarjeta o un traspaso.",
                            "Toca «No cuenta».",
                            "Se queda en tu lista, sin restar.",
                        ], destination: .home)
        case .repetida:
            GuideLesson(group: .corregir, icon: "square.on.square", title: "Un pago se anotó dos veces",
                        keywords: "repetida duplicado doble duplicate double twice duplicados duplicada duplicadas duplicates",
                        steps: [
                            "Si dos pagos se parecen, uno puede decir «¿Repetida?».",
                            "Mantén el dedo: si es el mismo, bórralo.",
                            "Si fueron dos compras, toca «No es repetida».",
                        ], destination: .home)
        case .reportar:
            GuideLesson(group: .corregir, icon: "envelope", title: "Algo no se anotó bien",
                        keywords: "reportar ayuda error falla problema correo soporte contacto report help bug support mail contact fallo feedback email",
                        steps: [
                            "En ··· › Ajustes, toca «Algo no se anotó bien».",
                            "Mail abre un correo sin montos, comercios ni tarjetas. Sin Mail, ves a dónde escribir.",
                            "Lo lees y tú decides si lo mandas.",
                        ], destination: .settings)
        case .categorias:
            GuideLesson(group: .ver, icon: "chart.bar.fill", title: "¿En qué se me va el dinero?",
                        keywords: "categoria filtro porcentaje comida despensa category filter percent food",
                        steps: [
                            "Baja a «En qué se va».",
                            "Toca una categoría: quedan solo sus gastos.",
                            "Tócala otra vez para verlos todos.",
                        ], destination: .home)
        case .calendario:
            GuideLesson(group: .ver, icon: "calendar", title: "¿Qué gasté cada día?",
                        keywords: "dia semana ayer fecha boleto calendario day week yesterday ticket calendar",
                        steps: [
                            "Debajo del mes, toca «Calendario».",
                            "Toca un día para ver sus pagos y cobros. También ves cuánto falta por cobrarse.",
                        ], destination: .calendar)
        case .meses:
            GuideLesson(group: .ver, icon: "chevron.left", title: "Ver otro mes",
                        keywords: "mes pasado anterior historial previous last month history",
                        steps: [
                            "Con ‹ vas al mes anterior; con ›, regresas.",
                            "Mantén ‹ y elige cualquier mes de la lista.",
                        ], destination: .home)
        case .buscar:
            GuideLesson(group: .ver, icon: "magnifyingglass", title: "Encontrar un gasto",
                        keywords: "buscar busqueda lupa donde search find historial localizar filtrar pagos look up payments",
                        steps: [
                            "Toca la lupa.",
                            "Escribe un comercio, un mes o un monto.",
                        ], destination: .search)
        case .cobro:
            GuideLesson(group: .cobros, icon: "repeat", title: "Anotar un cobro",
                        keywords: "luz suscripciones rent power cobros fijos recurrentes streaming gimnasio agregar cobro apartar fixed recurring gym charges set aside suscripcion renta netflix bills subscriptions gastos automaticos",
                        steps: [
                            "En ··· › Cobros, toca «Agregar cobro».",
                            "Escribe el monto, el nombre y cada cuándo se cobra.",
                            "Se aparta antes de calcular tu tope diario.",
                        ], destination: .charges)
        case .formas:
            GuideLesson(group: .cobros, icon: "list.bullet", title: "Las tres maneras de anotarse",
                        keywords: "como se anota solo cuando llegue mi pago automatico efectivo how logged on its own arrives",
                        steps: [
                            "«Cuando llegue mi pago»: si lo cobran a tu tarjeta.",
                            "«Solo»: Spendiem lo anota ese día. Renta, efectivo.",
                            "Si no llega el pago, puedes anotarlo tú al revisar el cobro.",
                        ], destination: .charges)
        case .verificar:
            GuideLesson(group: .cobros, icon: "questionmark.circle", title: "Me pregunta «¿Se cobró?»",
                        keywords: "por verificar revisar no llego es este to check review missing conciliar pendiente cargos",
                        steps: [
                            "En Calendario toca «Revisar», o abre el cobro «Por verificar» en Cobros.",
                            "Si ves tu pago, toca «Es este».",
                            "Si no está, puedes anotarlo cuando llegue el día o elegir «Esta vez no se cobró».",
                        ], destination: .charges)
        case .aviso:
            GuideLesson(group: .cobros, icon: "bell.badge", title: "Que me avise antes de un cobro",
                        keywords: "aviso recordatorio notificacion anual renovar reminder notification yearly renew alerta avisos alerts notifications",
                        steps: [
                            "Abre el cobro y enciende «Avisarme antes».",
                            "Permite los avisos. Llegan un día antes. Para cobros anuales, una semana antes o, si falta menos, un día antes o esa mañana.",
                        ], destination: .charges)
        case .juntar:
            GuideLesson(group: .cobros, icon: "rectangle.stack", title: "Juntar pagos que se repiten",
                        keywords: "detecta suscripcion igual se repite detect subscription same repeats group",
                        steps: [
                            "En «Calendario» sale lo que parece repetirse.",
                            "Toca «Juntar», revisa los pagos y confirma «Juntar».",
                            "Desde ahí sabes cuándo viene el siguiente.",
                        ], destination: .calendar)
        case .dejar:
            GuideLesson(group: .cobros, icon: "stop.circle", title: "Que un cobro deje de repetirse",
                        keywords: "cancelar quitar cobro ya no pago terminar cancel end stop",
                        steps: [
                            "En ··· › Cobros, deslízalo a la izquierda.",
                            "Toca «Dejar de repetir» y confirma. Lo anotado se queda.",
                            "Ojo: esto no lo cancela con la empresa.",
                        ], destination: .charges)
        case .tarjetas:
            GuideLesson(group: .monedas, icon: "creditcard", title: "Mis tarjetas y formas de pago",
                        keywords: "efectivo debito credito defecto estrella cash debit credit default star metodo predeterminada payment method",
                        steps: [
                            "Ve a ··· › Categorías.",
                            "Con «Nueva» agregas otra, con ícono y color.",
                            "La de la estrella ya viene elegida al anotar.",
                        ], destination: .catalogs)
        case .ocultar:
            GuideLesson(group: .monedas, icon: "eye.slash", title: "Crear u ocultar categorías",
                        keywords: "nueva categoria icono color esconder new hide icon",
                        steps: [
                            "En ··· › Categorías, toca «Nueva» o elige una categoría.",
                            "Cámbiala u ocúltala al anotar.",
                            "Ocultarla no borra tus gastos.",
                        ], destination: .catalogs)
        case .moneda:
            GuideLesson(group: .monedas, icon: "dollarsign.circle", title: "Compré en otra moneda",
                        keywords: "dolares euros viaje cambio tipo de dollars travel exchange divisas usd eur pesos currency",
                        steps: [
                            "Se guarda en su moneda, como llegó.",
                            "No se suma a tu mes: aparece aparte.",
                            "La principal se cambia en ··· › Ajustes.",
                        ], destination: .settings)
        case .widget:
            GuideLesson(group: .fuera, icon: "plus.app", title: "En mi pantalla de inicio",
                        keywords: "widget chico mediano inicio small medium home widgets agregar pantalla screen",
                        steps: [
                            "Mantén el dedo en la pantalla y toca «Editar».",
                            "«Agregar widget», busca Spendiem y elige.",
                            "El mediano también muestra en qué se va.",
                        ], destination: .homeScreen, outside: "Se pone desde tu pantalla de inicio.")
        case .bloqueo:
            GuideLesson(group: .fuera, icon: "lock", title: "Con el iPhone bloqueado",
                        keywords: "widget bloqueo lock screen",
                        steps: [
                            "Mantén el dedo y toca «Personalizar».",
                            "Toca los widgets y elige Spendiem.",
                        ], destination: .lockScreen, outside: "Se pone desde tu pantalla bloqueada.")
        case .respaldo:
            GuideLesson(group: .datos, icon: "lock.doc", title: "Guardar una copia cada día",
                        keywords: "respaldo copia backup icloud restaurar seguridad restore safe de recuperar contraseña password nuevo iphone back up recover data",
                        steps: [
                            "Ve a ··· › Ajustes › Respaldo diario.",
                            "Con iCloud, Spendiem hace una copia diaria. Sin iCloud, ponle contraseña y elige dónde guardarla.",
                            "Se hace al abrir la app. Se guardan los últimos 30 días y uno por mes.",
                        ], destination: .backup)
        case .donde:
            GuideLesson(group: .datos, icon: "icloud", title: "¿Dónde están mis gastos?",
                        keywords: "privacidad icloud servidor cuenta datos privacy server account data nube seguridad sync sincronizar",
                        steps: [
                            "En tu iPhone y, si usas iCloud con Spendiem, también en tu iCloud.",
                            "Spendiem no tiene servidor ni te pide cuenta.",
                            "En ··· › Ajustes, «Privacidad» lo cuenta todo.",
                        ], destination: .settings)
        case .csv:
            GuideLesson(group: .datos, icon: "tablecells", title: "Llevármelos a una hoja de cálculo",
                        keywords: "csv excel numbers exportar importar export import hoja calculo spreadsheet descargar download archivo",
                        steps: [
                            "En ··· › Ajustes, toca «Exportar CSV».",
                            "«Importar CSV» omite los que ya tienes y te pregunta por los que se parecen.",
                            "Ojo: no sustituye al respaldo.",
                        ], destination: .settings)
        case .dedo:
            GuideLesson(group: .trucos, icon: "hand.point.up.left", title: "Lee tu mes con el dedo",
                        keywords: "boleto deslizar barra ticket slide arrastrar scrub drag",
                        steps: [
                            "Mantén el dedo en el boleto y deslízalo.",
                            "Cada día te dice cuánto fue y cuántos pagos.",
                        ], destination: .home)
        case .menu:
            GuideLesson(group: .trucos, icon: "text.justify", title: "Todo desde el pago, sin abrirlo",
                        keywords: "mantener menu anotar otra vez categoria hold again category",
                        steps: [
                            "Mantén el dedo sobre un pago.",
                            "Cámbiale la categoría o anótalo otra vez.",
                        ], destination: .home)
        case .frase:
            GuideLesson(group: .trucos, icon: "quote.bubble", title: "Un gasto en una sola frase",
                        keywords: "siri voz ayer efectivo voice yesterday cash dictar dictado dictation",
                        steps: [
                            "Di «Anota esto en Spendiem».",
                            "Luego: «230 de tacos ayer, en efectivo».",
                        ], destination: .siri, outside: "Se lo dices a Siri, desde cualquier pantalla.")
        case .vercomo:
            GuideLesson(group: .trucos, icon: "square.grid.2x2", title: "Lista, mosaico o mínima",
                        keywords: "ver como vista aspecto view as look minimalista ocultar cambiar",
                        steps: [
                            "Toca ··· y elige en «Ver como».",
                            "Cambia cómo se ve «En qué se va».",
                        ], destination: .home)
        case .nocuentan:
            GuideLesson(group: .trucos, icon: "magnifyingglass", title: "Repasa lo que no cuenta",
                        keywords: "no cuentan excluidos busqueda excluded gastos pagos",
                        steps: [
                            "Toca la lupa y elige «No cuentan».",
                            "Salen juntos, de todos los meses.",
                        ], destination: .search)
        case .lugar:
            GuideLesson(group: .trucos, icon: "mappin.and.ellipse", title: "Recuerda dónde pagaste",
                        keywords: "ubicacion mapa lugar donde location map place localizacion gps sitios",
                        steps: [
                            "En ··· › Ajustes, enciende «Guardar dónde pagas».",
                            "Con permiso de ubicación, verás el mapa en los gastos que se anoten con un lugar.",
                        ], destination: .settings)
        case .accion:
            GuideLesson(group: .trucos, icon: "iphone", title: "Anotar con un botón del iPhone",
                        keywords: "boton de accion centro control atajo action button center atajos shortcuts",
                        steps: [
                            "En «Botón de Acción», elige «Atajo».",
                            "Elige «Abrir para anotar un gasto». Mantén presionado el botón.",
                        ], destination: .actionButton, outside: "Se pone en Ajustes del iPhone › Botón de Acción.")
        }
    }

    public static let walletHelp: [(question: LocalizedStringResource, answer: LocalizedStringResource)] = [
        ("¿Qué se anota solo?", WalletSetup.coverage),
        (WalletSetup.noArrival,
         "Comprueba que la automatización esté activa en Atajos. Revisa los avisos de Wallet en iOS 27 y las tarjetas elegidas en iOS 26."),
        ("¿Ya tenía el atajo?",
         "Si ya recibes pagos, conserva tu atajo aunque la app haya cambiado de nombre. En otro iPhone, revisa la automatización en ese teléfono."),
        ("Se anota dos veces",
         "Deja un solo atajo activo: si dos anotan tus pagos, apaga el más viejo. Revisa «¿Repetida?» en Hoy antes de borrar."),
        ("No veo Atajos al compartir",
         "Desliza la fila de apps hasta «Más». Si borraste Atajos, reinstálala desde App Store. Ábrela y vuelve a intentar."),
        ("Mi iPhone tiene iOS 26",
         "Son 8 pasos. Si está disponible, una ventanita te sigue a Atajos. Se anota lo que pagas acercando el teléfono."),
        ("No uso Wallet",
         "Anota con «+». En el menú Más, abre Ajustes y apaga «Avisar si no llegan pagos»."),
    ]
}

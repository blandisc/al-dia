import CentavoCore
import Foundation

extension GuideTopic {
    /// The example is one VoiceOver element, independent of the current frame.
    var summary: LocalizedStringResource {
        switch self {
        case .hoy: "Cada gasto que cuenta baja la cifra de hoy hasta que aparece el exceso en rojo."
        case .presupuesto: "Cambiar el presupuesto del mes cambia lo que toca por día."
        case .sobra: "Los $77 de hoy pueden pasar a mañana o repartirse entre los días que quedan."
        case .cuenta: "«ver cuenta» muestra cómo se calcula la cifra de hoy."
        case .wallet: "El ejemplo muestra cómo conectar Wallet para que las compras lleguen solas."
        case .mano: "Un pago en la panadería se agrega con + y se guarda en Comida."
        case .siri: "Siri anota un gasto y responde cuánto puedes gastar hoy."
        case .devolucion: "Al cambiar un gasto a devolución, se resta del total."
        case .editar: "El próximo pago del mismo comercio llega con el nombre y la categoría que elegiste."
        case .borrar: "Tras confirmar el borrado, «Deshacer» recupera el pago."
        case .nocuenta: "Un traspaso o pago de tarjeta se queda en la lista sin restar."
        case .repetida: "De dos pagos iguales puedes borrar uno o confirmar que fueron dos compras."
        case .reportar: "El correo de ayuda deja fuera montos, comercios y tarjetas."
        case .categorias: "Elegir Transporte filtra los pagos y elegirlo otra vez quita el filtro."
        case .calendario: "El calendario muestra los pagos del día que eliges."
        case .meses: "Las flechas cambian de mes y la lista permite saltar a agosto."
        case .buscar: "La lupa encuentra pagos por comercio, mes o monto."
        case .cobro: "Apartar el gimnasio y la renta reduce lo disponible por día."
        case .formas: "Un cobro puede esperar tu pago, anotarse solo o completarse a mano al revisarlo."
        case .verificar: "«Es este» vincula el pago del gimnasio sin volver a anotarlo."
        case .aviso: "El iPhone te recuerda el cobro del gimnasio un día antes."
        case .juntar: "Tres pagos de películas quedan juntos como un cobro que se repite."
        case .dejar: "Dejar de repetir el gimnasio conserva los pagos anteriores."
        case .tarjetas: "La estrella identifica la tarjeta que se elige al anotar."
        case .ocultar: "Una categoría oculta deja de ofrecerse al anotar."
        case .moneda: "La compra en dólares se muestra aparte del total en pesos."
        case .widget: "El widget muestra la cifra del día, el mes o el gasto por categoría."
        case .bloqueo: "Dos widgets muestran cuánto queda hoy con el iPhone bloqueado."
        case .respaldo: "Una copia protegida del mes queda guardada con la fecha de hoy."
        case .donde: "Si usas iCloud, el gasto anotado en tu iPhone también llega a tu nube privada."
        case .csv: "El CSV lleva cada gasto a un renglón de la hoja de cálculo."
        case .dedo: "Al deslizar el dedo por el boleto ves cuánto gastaste y cuántos pagos hiciste cada día."
        case .menu: "El menú de un pago permite cambiar su categoría y anotarlo otra vez."
        case .frase: "Siri anota los tacos de ayer en efectivo con una sola frase."
        case .vercomo: "«En qué se va» cambia de lista a mosaico y se oculta en la vista mínima."
        case .nocuentan: "La lupa reúne los pagos que no cuentan de todos los meses."
        case .lugar: "Con permiso de ubicación, un mapa muestra dónde pagaste."
        case .accion: "El botón de Acción puede abrir un gasto nuevo."
        }
    }
}

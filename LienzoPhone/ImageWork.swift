import Foundation

/// Trabajo pesado con imágenes (decodificar JPEG grandes, Vision) en colas propias y limitadas.
///
/// Estas llamadas bloquean su hilo mientras trabajan. Si se hacen dentro de Swift Concurrency
/// ocupan los pocos hilos que comparte toda la app (tantos como núcleos) y, con muchas tarjetas
/// a la vez, la interfaz, las descargas y las miniaturas se quedan esperando. Aquí cada tipo de
/// trabajo tiene su cola con un máximo de tareas simultáneas, y si la tarea de Swift que lo pidió
/// se cancela (p. ej. la tarjeta salió de la pantalla), el trabajo pendiente se descarta.
enum ImageWork {
    enum Kind {
        /// Miniaturas de la cuadrícula y de «Mis fondos»: pequeñas y muchas.
        case thumbnail
        /// Imágenes completas para las tarjetas nítidas de la vista celular.
        case preview
        /// La imagen que abre el editor: tiene prioridad.
        case editor
        /// Vision (caras y zona llamativa), siempre de una en una.
        case vision
    }

    private static func queue(named name: String, concurrent: Int) -> OperationQueue {
        let q = OperationQueue()
        q.name = "Lienzo.\(name)"
        q.maxConcurrentOperationCount = concurrent
        q.qualityOfService = .userInitiated
        return q
    }

    private static let thumbnails = queue(named: "thumbnails", concurrent: 3)
    private static let previews = queue(named: "previews", concurrent: 2)
    private static let editor = queue(named: "editor", concurrent: 1)
    private static let vision = queue(named: "vision", concurrent: 1)

    /// Ejecuta `work` en la cola de su tipo. Devuelve `nil` si se canceló antes de empezar.
    static func run<T>(_ kind: Kind, priority: Operation.QueuePriority = .normal,
                       _ work: @escaping @Sendable () -> T?) async -> T? {
        if Task.isCancelled { return nil }
        let queue: OperationQueue
        switch kind {
        case .thumbnail: queue = thumbnails
        case .preview: queue = previews
        case .editor: queue = editor
        case .vision: queue = vision
        }
        let holder = OperationHolder()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
                let result = ResultBox<T>()
                let operation = BlockOperation { result.value = work() }
                operation.queuePriority = priority
                // Se llama al terminar, también si se canceló antes de empezar: siempre responde.
                operation.completionBlock = { continuation.resume(returning: result.value) }
                holder.set(operation)
                queue.addOperation(operation)
            }
        } onCancel: {
            holder.cancel()
        }
    }
}

private final class ResultBox<T>: @unchecked Sendable {
    var value: T?
}

/// Guarda la operación para poder cancelarla, aunque la cancelación llegue antes de crearla.
private final class OperationHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var operation: Operation?
    private var cancelled = false

    func set(_ op: Operation) {
        lock.lock()
        operation = op
        let alreadyCancelled = cancelled
        lock.unlock()
        if alreadyCancelled { op.cancel() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let op = operation
        lock.unlock()
        op?.cancel()
    }
}

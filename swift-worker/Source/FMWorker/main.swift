import Foundation
import FoundationModels

private struct WorkerRequest: Decodable {
    let id: String
    let op: String?
    let instructions: String?
    let prompt: String?
    let temperature: Double?
    let greedy: Bool?
    let responseSchema: SchemaNode?

    enum CodingKeys: String, CodingKey {
        case id
        case op
        case instructions
        case prompt
        case temperature
        case greedy
        case responseSchema = "response_schema"
    }
}

private struct SchemaProperty: Decodable {
    let name: String
    let description: String?
    let schema: SchemaNode
}

private final class SchemaNode: Decodable {
    let kind: String
    let name: String?
    let description: String?
    let properties: [SchemaProperty]?
    let items: SchemaNode?
    let enumValues: [String]?
    let minimumElements: Int?
    let maximumElements: Int?
    let minimum: Double?
    let maximum: Double?

    enum CodingKeys: String, CodingKey {
        case kind
        case name
        case description
        case properties
        case items
        case enumValues = "enum_values"
        case minimumElements = "minimum_elements"
        case maximumElements = "maximum_elements"
        case minimum
        case maximum
    }
}

private struct WorkerResponse: Encodable {
    let id: String
    let ok: Bool
    let content: String?
    let availability: String?
    let error: String?
}

private enum SchemaBridgeError: LocalizedError {
    case missingField(String)
    case unsupportedKind(String)
    case invalidIntegerBound(Double)

    var errorDescription: String? {
        switch self {
        case .missingField(let field):
            return "response schema is missing required field: \(field)"
        case .unsupportedKind(let kind):
            return "unsupported response schema kind: \(kind)"
        case .invalidIntegerBound(let value):
            return "integer bound is not exactly representable as Int: \(value)"
        }
    }
}

@main
struct FMWorker {
    static func main() async {
        while let line = readLine(strippingNewline: true) {
            guard !line.isEmpty, let data = line.data(using: .utf8) else {
                continue
            }

            do {
                let request = try JSONDecoder().decode(WorkerRequest.self, from: data)
                let response = try await handle(request)
                emit(response)
            } catch {
                emit(
                    WorkerResponse(
                        id: "unknown",
                        ok: false,
                        content: nil,
                        availability: nil,
                        error: String(describing: error)
                    )
                )
            }
        }
    }

    private static func handle(_ request: WorkerRequest) async throws -> WorkerResponse {
        let model = SystemLanguageModel.default

        if request.op == "availability" {
            return WorkerResponse(
                id: request.id,
                ok: model.availability == .available,
                content: nil,
                availability: describe(model.availability),
                error: nil
            )
        }

        guard model.availability == .available else {
            return WorkerResponse(
                id: request.id,
                ok: false,
                content: nil,
                availability: describe(model.availability),
                error: "SystemLanguageModel is unavailable: \(describe(model.availability))"
            )
        }

        guard let prompt = request.prompt, !prompt.isEmpty else {
            return WorkerResponse(
                id: request.id,
                ok: false,
                content: nil,
                availability: "available",
                error: "prompt is required"
            )
        }

        let session: LanguageModelSession
        if let instructions = request.instructions, !instructions.isEmpty {
            session = LanguageModelSession(instructions: instructions)
        } else {
            session = LanguageModelSession()
        }

        let options: GenerationOptions
        if request.greedy == true {
            options = GenerationOptions(sampling: .greedy)
        } else if let temperature = request.temperature {
            options = GenerationOptions(temperature: temperature)
        } else {
            options = GenerationOptions()
        }

        let content: String
        if let responseSchema = request.responseSchema {
            let dynamicSchema = try makeDynamicSchema(responseSchema)
            let generationSchema = try GenerationSchema(
                root: dynamicSchema,
                dependencies: []
            )
            let result = try await session.respond(
                to: prompt,
                schema: generationSchema,
                includeSchemaInPrompt: true,
                options: options
            )
            content = result.content.jsonString
        } else {
            let result = try await session.respond(to: prompt, options: options)
            content = result.content
        }

        return WorkerResponse(
            id: request.id,
            ok: true,
            content: content,
            availability: "available",
            error: nil
        )
    }

    private static func makeDynamicSchema(
        _ node: SchemaNode,
        fallbackName: String = "Response"
    ) throws -> DynamicGenerationSchema {
        switch node.kind {
        case "string":
            var guides: [GenerationGuide<String>] = []
            if let enumValues = node.enumValues {
                guides.append(.anyOf(enumValues))
            }
            return DynamicGenerationSchema(type: String.self, guides: guides)

        case "integer":
            var guides: [GenerationGuide<Int>] = []
            if let minimum = node.minimum {
                guides.append(.minimum(try exactInt(minimum)))
            }
            if let maximum = node.maximum {
                guides.append(.maximum(try exactInt(maximum)))
            }
            return DynamicGenerationSchema(type: Int.self, guides: guides)

        case "number":
            var guides: [GenerationGuide<Double>] = []
            if let minimum = node.minimum {
                guides.append(.minimum(minimum))
            }
            if let maximum = node.maximum {
                guides.append(.maximum(maximum))
            }
            return DynamicGenerationSchema(type: Double.self, guides: guides)

        case "boolean":
            return DynamicGenerationSchema(type: Bool.self)

        case "array":
            guard let items = node.items else {
                throw SchemaBridgeError.missingField("items")
            }
            return DynamicGenerationSchema(
                arrayOf: try makeDynamicSchema(
                    items,
                    fallbackName: "\(fallbackName)_Item"
                ),
                minimumElements: node.minimumElements,
                maximumElements: node.maximumElements
            )

        case "object":
            guard let properties = node.properties else {
                throw SchemaBridgeError.missingField("properties")
            }
            let dynamicProperties = try properties.map { property in
                DynamicGenerationSchema.Property(
                    name: property.name,
                    description: property.description,
                    schema: try makeDynamicSchema(
                        property.schema,
                        fallbackName: "\(fallbackName)_\(property.name)"
                    )
                )
            }
            return DynamicGenerationSchema(
                name: node.name ?? fallbackName,
                description: node.description,
                properties: dynamicProperties
            )

        default:
            throw SchemaBridgeError.unsupportedKind(node.kind)
        }
    }

    private static func exactInt(_ value: Double) throws -> Int {
        guard value.isFinite,
              value.rounded(.towardZero) == value,
              value >= Double(Int.min),
              value <= Double(Int.max)
        else {
            throw SchemaBridgeError.invalidIntegerBound(value)
        }
        return Int(value)
    }

    private static func describe(_ availability: SystemLanguageModel.Availability) -> String {
        switch availability {
        case .available:
            return "available"
        case .unavailable(let reason):
            return "unavailable:\(String(describing: reason))"
        }
    }

    private static func emit(_ response: WorkerResponse) {
        do {
            let data = try JSONEncoder().encode(response)
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data([0x0A]))
        } catch {
            let fallback = #"{"id":"unknown","ok":false,"error":"response encoding failed"}"# + "\n"
            FileHandle.standardOutput.write(Data(fallback.utf8))
        }
    }
}

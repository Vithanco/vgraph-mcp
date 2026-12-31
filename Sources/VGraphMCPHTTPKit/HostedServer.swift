import Logging
import MCP
import VGraphMCPTools

extension MCPHTTPApp {
    /// The endpoint Cloud Run serves: every VGraph tool behind the stateless transport.
    public static func hosted(host: String, port: Int, logger: Logger) async throws -> MCPHTTPApp {
        let server = Server(
            name: "vgraph",
            version: "1.0.0",
            capabilities: .init(tools: .init(listChanged: false))
        )

        await server.setHandler(for: ListTools.self) { _, _ in
            .init(tools: VGraphTools.all.map(\.definition))
        }

        await server.setHandler(for: CallTool.self) { params, _ in
            guard let tool = VGraphTools.all.first(where: { $0.definition.name == params.name }) else {
                return .init(
                    content: [.text("Unknown tool: \(params.name)")],
                    isError: true
                )
            }
            return await tool.handle(params)
        }

        let transport = StatelessHTTPServerTransport(
            validators: [
                OriginValidator.disabled,
                AcceptHeaderValidator(mode: .requiresJSON),
                ContentTypeValidator(),
                ProtocolVersionValidator(),
            ],
            logger: logger
        )
        try await server.start(transport: transport)
        return MCPHTTPApp(transport: transport, host: host, port: port, logger: logger)
    }
}

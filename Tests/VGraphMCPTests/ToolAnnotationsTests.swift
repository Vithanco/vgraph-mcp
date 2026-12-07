import MCP
import Testing
import VGraphMCPTools

// Clients decide from these hints which calls need the user's confirmation.
// A new tool that writes somewhere must say so here, not inherit "read-only".
@Suite("Tool annotations")
struct ToolAnnotationsTests {

    @Test("every tool reads only and stays within its inputs", arguments: VGraphTools.all.map { $0.definition.name })
    func readOnlyClosedWorld(name: String) throws {
        let tool = try #require(VGraphTools.all.first { $0.definition.name == name }).definition
        #expect(tool.annotations.readOnlyHint == true)
        #expect(tool.annotations.openWorldHint == false)
    }
}

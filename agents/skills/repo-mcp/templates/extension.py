"""repo-mcp extension: project-specific read-only tools for <project-name>.

Loaded by repo-mcp (``extensions: [<extension-file>]`` in repo-mcp.yaml), bind-mounted next to the
config. Trusted code: it runs with the server's permissions and is not sandboxed by the access
policy. Keep every tool read-only, read through ``context`` helpers or fixed server-side paths,
and wrap existing project logic instead of duplicating it.

Dependencies beyond repo-mcp (fastmcp, pydantic) need the project Dockerfile (templates/Dockerfile).
"""

from __future__ import annotations

from typing import Annotated, Any

from fastmcp import FastMCP
from fastmcp.exceptions import ToolError
from pydantic import Field
from repo_mcp.extensions import ExtensionContext

READ_ONLY = {"readOnlyHint": True, "destructiveHint": False, "openWorldHint": False}


def register_tools(server: FastMCP, context: ExtensionContext) -> None:
    # Fail at startup (not per call) if a root the tools rely on is missing.
    # if "data" not in context.policy.roots:
    #     raise RuntimeError("this extension needs an additional root named 'data'")
    # base = context.policy.roots["data"].path   # absolute path of a root, for fixed lookups

    @server.tool(annotations=READ_ONLY)
    def example_tool(
        name: Annotated[str, Field(description="What the client passes.")],
    ) -> dict[str, Any]:
        """One-line description the reviewer sees. Say when to call it."""
        try:
            text = context.read_text(f"docs/{name}.md")  # policy-checked, like read_file
        except Exception as e:
            # repo-mcp masks unexpected exceptions ("Error calling tool ..."). Raise ToolError
            # for anything the client should see (bad input, SQL errors, missing data).
            raise ToolError(f"cannot read docs/{name}.md") from e
        return {"name": name, "lines": text.count("\n") + 1}

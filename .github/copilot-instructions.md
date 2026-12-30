# AGNT workspace instructions

Use VS Code tools autonomously:

- use built-in read and search tools to inspect the workspace;
- use built-in edit tools to change existing files;
- use built-in terminal tools for commands and tests;
- use AGNT MCP tools for repository evidence and AGNT-specific operations.

For repository changes:

- inspect the target and related code before editing;
- use edit or replace tools for existing files;
- preserve unrelated content;
- verify the result and report only performed checks;
- never claim that `#codebase` ran unless a workspace search tool returned evidence.

AGNT MCP tools include `repo_map`, `codebase_search`, `file_read`, `file_write`, `file_replace`, `file_append`, `git_status`, `git_diff`, `git_log` and `official_doc_fetch`.

Do not invent files, skills, URLs or repository facts. Report file and line references only for paths that exist in the workspace.

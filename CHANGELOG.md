# Changelog

What changed for people who install and use the InboundSavvy Webmaster skill.

## 2026-12-23

- **The one-line install works.** `curl ... | bash` used to skip the token
  question and write a broken `.mcp.json`. It now asks for your token in the
  terminal. If you installed that way and Claude Code cannot connect, delete
  `.mcp.json` and run the installer again.
- **Your token stays out of git in one more case.** When your `.gitignore` did
  not end with a newline, the old installer glued its first new entry onto your
  last line, so neither rule worked. Look for a line ending in `.mcp.json` or
  `is_mcp_*` with other text in front of it, such as `.env.mcp.json`, and split
  it into two lines: running the installer again does not repair it. If a file
  that either rule should have hidden was committed, rotate the token and any
  other secret in it.
- **A badly pasted token is refused** instead of written to a config that does
  not work.

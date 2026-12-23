# Changelog

What changed for people who install and use the InboundSavvy Webmaster skill.

## 2026-12-23

- **The one-line install works.** `curl ... | bash` used to skip the token
  question and write a broken `.mcp.json`. It now asks for your token in the
  terminal. If you installed that way and Claude Code cannot connect, delete
  `.mcp.json` and run the installer again.
- **Your token stays out of git in one more case.** When your `.gitignore` did
  not end with a newline, `.mcp.json` was not ignored. Check that `.mcp.json` is
  on a line of its own in yours. If it was committed, rotate the token.
- **A badly pasted token is refused** instead of written to a config that does
  not work.

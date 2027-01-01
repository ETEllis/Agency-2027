# Security Policy

Agency runs local daemons, talks to model providers, and can read local provider credentials, so security reports matter.

## Supported Version

Include the exact branch and revision in your report. For the Studio preview, identify the affected client, host version and access level. The default branch carries the original terminal until a reviewed change is merged.

## Reporting A Vulnerability

Please do not open a public issue for a suspected credential leak, sandbox escape, command execution bug, or provider-auth vulnerability.

Use GitHub private vulnerability reporting if it is enabled for the repository. If it is not available, contact the maintainer through the GitHub profile. Please include the following information.

- A concise description of the issue.
- Steps to reproduce.
- Affected OS and shell.
- Whether secrets, filesystem access, network access, or model-provider credentials are involved.

## Local Secret Hygiene

Agency intentionally ignores `.env`, `.tmp`, generated binaries, proof logs, and local agent state. Codex execution uses a read-only sandbox unless `AGENCY_CODEX_UNSANDBOXED=true` is explicitly set.


## Private offices

Keep the Studio data directory, owner token, pairing links, TLS material and logs outside the repository. Share a room-scoped pairing token with a trusted device and revoke it when access ends. Check a certificate fingerprint on a separate channel. Treat any loopback proxy as a service you must trust. A local URL cannot guarantee the service behind it stays offline.

A model response, speech transcript or inbound message is untrusted input. Review the exact target and effect before approving an external action. When reporting a bug, replace any live credentials and private conversation material with disposable examples.

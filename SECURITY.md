# Security policy

## Supported version

Security fixes are applied to the newest Crews public beta.
Older beta builds should be upgraded rather than treated as supported.

## Report a vulnerability privately

Use GitHub's private vulnerability report:

support@kadaken.com

Include the affected version, impact, and minimal reproduction. Do not include
real credentials, private source code, raw Inspect output, or other people's
data. A redacted disposable project is preferred.

For ordinary bugs, use the public issue tracker after reviewing and redacting
logs, paths, prompts, diffs, remotes, and screenshots.

## Scope and expectations

Crews launches locally installed AI clients under the current operating-system
user. It does not claim to sandbox a client beyond the client and OS safety
mode selected by the user. See [docs/SECURITY_MODEL.md](docs/SECURITY_MODEL.md)
for the trust boundary and known beta limitations.

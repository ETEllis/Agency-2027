# Working in this repository

[Run the shared office](README.md#run-agency) · [Source map](HANDOFF.md) · [Tests and contributions](CONTRIBUTING.md)

## Compatibility

Call the product Agency. Keep the module `github.com/ETEllis/teamcode`, legacy schema names, existing import paths and upstream notices intact. The original coding terminal and the Studio client can coexist. Inspect their storage roots before diagnosing a missing session.

The shared host starts with `agency studio serve`. The distributed terminal uses the [original configuration](.teamcode.json), Redis, Overmind and the daemons named in [Procfile](Procfile). Its local state is under `.teamcode/agency/`. Studio stores its office outside the source checkout in `~/.agency/studio` unless configured otherwise.

## Code conventions

- Format edited Go files with `gofmt`. Pass a context first to request-scoped work. Cancel long-running goroutines when the owning operation ends.
- Use concrete types inside the service. Keep generic maps at the JSON, schema, tool and configuration boundaries. Wrap errors with context and preserve their causes.
- Changes in [the original application](internal/app), [runtime](internal/agency), [terminal](internal/tui) and [collaboration services](internal/team) should respect their existing responsibilities. The original database uses Goose migrations and sqlc in [internal/db](internal/db).
- Keep local workspaces, generated credentials, release packages, provider logs and unpublished campaign material outside source control.
- See the [current release notes](docs/STUDIO_RELEASE.md) for what has been tested. Historical V1 plans describe earlier milestones.

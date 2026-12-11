# 0001. One source for the assistant API contract

Accepted on 2026-12-11.

## Context

The OpenAPI document, widget catalog, public widget schema and handwritten validators described different payloads. In particular, the HTTP envelope could contain array data for long-term goals and agent activity. The public schema illustrated a different envelope and several responses advertised individual links without GET routes.

## Decision

`docs/api_spec.yaml` is the authoritative OpenAPI 3.1 document. Widget discriminators and their payload schemas select the existing DailyBriefing columns. The HTTP API validates the envelope and payload before an account-scoped write. Existing dashboard completion, push and callback paths use the same contract for their input and output.

The catalog and generated references use the exact spec version and SHA-256. Committed reference files use an unset producer revision so regeneration is deterministic. The image build stamps them with the same commit used by deploy status and the live catalog.

The original published version `1` is compared as `1.0.0`. Version `2.0.0` closes schemas, rejects malformed submissions, removes unresolved individual self links and gives SSE actions a distinct event name. The generated API reference includes the migration steps.

## Consequences

The existing Rails test job checks regeneration, route and schema coverage, version compatibility against the target main revision and registered consumer behavior. The same job runs on main pushes and prints consumer results with producer identity. The repository registry contains one assistant protocol harness and an empty external client list. The harness verifies repository behavior through HTTP and does not measure external adoption.

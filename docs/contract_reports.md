# Daybreak contract conformance reports

The **Contract evidence** workflow runs the Rails suite against the exact pull request head or the commit pushed to main. Each run checks generated reference drift and publishes coverage, semantic version comparison, registered consumer results, and per-test results. The existing CI workflow remains the repository's CI gate.

## Read a report through GitHub REST

1. GET `https://api.github.com/repos/dotdevlabs/daybreak/commits/<tested-sha>/check-runs?check_name=Daybreak%20contract%20report%3A%20index&filter=all`. Follow pagination if needed. Pick the index for the intended run ID and attempt.
2. Read the index check's `output.text` as JSON. Fetch each URL in `manifest.parts` directly through `GET /repos/dotdevlabs/daybreak/check-runs/<id>`.
3. Parse each part's `output.text` as JSON. Join the decoded `content` strings in part order without adding separators. Confirm the part and assembled file SHA-256 values. The assembled manifest lists the checksums, sizes and ordered part URLs for each report. Fetch and assemble each report the same way.

The manifest records the tested revision, exact baseline, contract version and digest, event phase, run identity, drift status and original Rails exit status. Check `required`, `missing`, `invalid` and the index conclusion before relying on the results. A partial run has `full_suite: false` and publishes `coverage_partial_report.json` when available. Failed runs publish available reports. Test failures retain their outcome and exception type. Publication withholds free-form runtime diagnostics that could include request or credential data.

For pull requests with a read-only token, the workflow validates report generation and emits a notice that check-run publication was skipped.

## Historical replay for PR #55

The two snapshots in [contract_evidence](contract_evidence) were regenerated from detached worktrees with the original baseline `c32dca6f7e239f3a613aac38f938c62058ace060`. Each snapshot includes a manifest and all four reports.

| Phase | Tested revision |
| --- | --- |
| Candidate | `744d2afa2acb7c03d0670695d28c9a9b2f63dd13` |
| Merged | `8b91161c2fde27586f34c4fc35e8fe4185fffb42` |

Read a snapshot file with `GET https://api.github.com/repos/dotdevlabs/daybreak/contents/docs/contract_evidence/<tested-sha>/<file>?ref=<commit-containing-snapshots>`. Start with `manifest.json` and use its file list to retrieve the reports. Send `Accept: application/vnd.github.raw+json` to receive the raw file body directly.

To repeat a historical run, dispatch **Contract evidence** from main with `subject_sha`, `baseline_sha` and `phase`. The test process uses the application at `subject_sha` and loads the reporter from the reporting overlay. The manifest labels replays `regenerated`. Its `overlay_sha` identifies the workflow commit for a dispatch, or the recorder Git blob for these local snapshots. The contract and producer identities come from the tested revision.

The registered consumer is Daybreak's in-repository Assistant Protocol Harness. The external registry is empty. A passing harness demonstrates local protocol conformance. Customer adoption requires independent evidence.

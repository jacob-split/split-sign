# Split Signature and Portal

## Ownership

Use the live jOS catalog and the existing Continuity task. Source lives on `jacob-split/split-sign` main. The Surface checkout is `/home/jacob/Split/src/split-sign`. The running revision comes from the app image label `org.opencontainers.image.revision`. Compare source, image and deployed assets before claiming a release.

- Portal Admin maintains the package and approved commercial terms. The website checks the complete profile, resolves template fields, prepares occurrences and decides when the application is complete.
- Split Signature owns templates, immutable submission snapshots, per-signer audit events and executed PDFs. Access the authorized original through the exact submission and merchant document.
- The jOS Control Plane owns the merchant record, active occurrences, delivery readiness, funding release and SMS challenge binding. The gateway sends account and completion notices to the apps inbox. A provider receipt and inbox observation are separate checks.

## Signing page privacy

Signature ships its own browser error reporter. The website proxy and signing host must return the exact script pinned in `app/views/layouts/_head_tags.html.erb`. It sends only fixed error categories, operation, HTTP status and source position. It omits signing URLs, freeform text, referrers, file names and stacks. The website receiver also filters older reports.

If the client changes, update the URL version with the first 16 hex digits of the script SHA-256 and the integrity value with its base64 digest. Run `node --test script/test_browser_client.mjs`. Label the release image with the full hex digest in `split.signature.browser_client_sha256`. The platform timer verifies that label without modifying the file. Compare the rendered tag and served bytes on both hosts after the timer runs.

## Preparing agreements

1. Use one merchant role in an unarchived reusable master in **Portal Agreements**. Give each field a clear name and stable ID. Set a known data path where the name is ambiguous. Place signature and initials controls where the person must approve. Use the application's date control for signing dates.
2. In Portal Admin select the template, inspect automatic matches and resolve every unmatched portal field. Confirm exact economics, label, choice values and recipient. Test a synthetic filled PDF, including multiline names and long addresses, before enabling a new form. A recognized label cannot establish the correct position on a new PDF.
3. Use the chosen onboarding package. Onyx uses 128 and 129, Payzli uses 136 and 129, and Payroc uses 1 with its TCG lease. These are presets, never a fallback list for an invalid selection. The website checks global and per-merchant configuration against the current catalog. Exclude archived items and merchant-specific copies.
4. Keep the delivery receipt (130) or installation record (2) separate. A pending draft may exist during onboarding. Release requires the applicable completed initial documents, actual delivery details and serial. The initial lease cannot certify receipt. Use the [funding guide](funding-agreement-operator-guide.md) for 95 and 94 after initial signing. Never use a funding master as an onboarding add-on.

`PortalAgreementRelease` blocks generic invitations and shared-link issuance of managed masters. Authenticated Portal creation requires one merchant signer, no outgoing invitations, SMS required, valid source metadata and an allowed stage. Positions 0–99 belong to initial agreements, 100–199 to separate follow-ups and 200 onward to the approved funding packet. The former review generator has no release authority. Its residual queued-job handler does no work.

## Mapping and page layout

- Fetch the same normalized fields for catalog review and submission creation. Portal uses `X-Split-Portal-Fields`. Only approved funding uses the matching state and optional program headers. [API contract](hq-api.md).
- `Templates::PortalFields` separates reported values that the imported form combined and supplies verified missing controls. `PortalLayout` keys each correction to the PDF attachment, field, page and original rectangle. Point sizes, alignment and wrapping apply to the snapshot. Author changes require another inspection.
- `portal_layouts/` and `portal_supplements.json` live in `lib/templates/`. Check each occurrence in the browser and the executed PDF. Look for clipped or overlapping text, wrong currency columns, boxes checked on a different row, duplicate fields, text on rules, inherited examples and signature areas over printed terms.
- `PortalDisclosures` checks the reviewed attachment checksum and expected areas. A changed funding master needs a new inspection and mapping. Never silence that error or copy a prior merchant's economics.
- A preview or prepared field must not silently alter the master, a historical agreement or another signer. A verified or signed occurrence is evidence. Preserve the prior record when preparing an authorized replacement.

## SMS and signing

The merchant must verify the pending packet by SMS. Login, an admin Google session and an email confirmation do not authorize agreement execution. An invalid code must block uploads and final submission. A service-authenticated GET may render the current merchant occurrence for review. The website checks ownership and packet selection. Signature checks the API account, merchant and submission. The ordinary slug remains locked.

`MerchantSigningProof` checks the exact merchant and submission, the active Control Plane verification and the same submitter’s `send_2fa_sms`, `phone_verified` and `complete_verification` events. The channel, provider, profile, document and accepted verification reference must agree. Preserve the original event keys on retry. Never create synthetic verification evidence against a live submission.

The merchant can scroll through every page. The typed signature and initials require one click for each printed position. Portal review keeps choices in memory, advances to the next agreement, then requests a single SMS verification for the pending initial documents. Upload and submission still require server-verified proof on each occurrence. The same-origin frame reports completion only on a successful, unredirected response. A reload discards unsubmitted choices. Delivery and Acceptance appears separately after the selected initial agreements and their verification are complete. It still requires actual delivery details and separate proof. Funding requires a separate approved release.

Onyx 128 has a supplemental ACH return fee cell on page 2, aligned with the chargeback row and reversal column. The Portal supplies the $25 default. Existing signed copies are unchanged.

## Writeback and recovery

- `MerchantPortalDocumentSync` uses `ControlPlaneClient` for the exact `merchant_documents` occurrence. Never choose a merchant by an ambiguous email. Persist the occurrence before granting access. A second submission using the same template has its own history.
- Check the original source receipt before resending or rebuilding. Compare the active document, submission, stage, digest, readiness, audit events, signed timestamp, downloadable original and Portal completion event. A stale job cannot replace a signed row or reopen an archived one.
- Missing answers go back to Portal. An unavailable Control Plane or conflicting audit event blocks signing until reconciled. A webhook, attachment or single completed signature cannot finish a multi-document application.
- Preserve private files, cookies, SMS codes, hashed identities and any protected fields within their owning services. Only report redacted outcomes and aggregate counts. Explicit authorization is required for real customer communication.

## Release and verification

- Database container: `split-target-docuseal-postgres`
- Redis container: `split-target-docuseal-redis-1`
- App container: `split-target-docuseal-app-1`

Surface serves `https://sign.split-llc.com` from `/srv/split-target/docuseal`. The app is `split-target-docuseal-app-1`. Preserve its data volume, `split-target-docuseal-postgres`, `split-target-docuseal-redis-1`, host-owned environment file, network aliases and [reserved address](../deploy/README.md). Keep root-owned credentials in place. Site and signing deployments must agree on the Portal API contract and available Control Plane schema.

1. Use disposable PostgreSQL, Redis and a clean test app. Run the relevant request, service, job and library specs via `script/isolated_agent_request_test.py`. Run the Ruby `script/test_*.rb` checks, Python script and deploy tests and `python3 script/export_hq_api.py --check`. Run `node --test script/test_portal_signing_text.mjs` and verify typed marks on the production browser assets. At phone width, check each review label and control, the last initials field, and the final PDF.
2. Record the current image ID, source revision, container, route and database health. Build a pinned app image from reviewed main including the new fields, layout files, [discovery schema](hq-api.md) and production webpack manifest. Verify the source diff includes removals. Do not use an API-only overlay to release application code.
3. Replace only the app. Preserve PostgreSQL, Redis, volume, secret file and both networks. Check the proxy and routing units. Read back the running revision and exact asset hashes. Verify loopback, public home and `/api/agent/readiness.json`, Rails and job startup and a protected read without logging private content.
4. Verify private, non-cacheable responses for signed PDFs and byte ranges. Verify a nonbinding test packet with the matching Portal build. Check invalid proof denial, a click per printed mark and one final verification per packet, completion writeback, protected download, deferred receipt and both internal inbox events. Production health checks must not contact a customer. For a failed rollout restore the previous app and matching proxy configuration, then recheck the same paths.

Public discovery at `/.well-known/agent.json`, `/.well-known/agent-card.json` and `/api/agent/` endpoints is descriptive. Public mutations remain disabled. Discovery is insufficient proof of payment terms, SMS delivery, signing or writeback.

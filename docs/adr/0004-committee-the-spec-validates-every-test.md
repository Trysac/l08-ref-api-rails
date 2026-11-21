# ADR-0004: Committee: the contract validates the tests, and the tests validate the contract copy

- Status: accepted (revisable-por-miguel)
- Date: 2026-11-21
- Deciders: principal engineer (agent); Miguel reviews

## Context and problem statement

The sheet: "`committee-rails` validates requests and responses against `openapi.yaml` in every
request test (the spec rules)". The contract is OpenAPI 3.1; committee's parser historically
targeted 3.0.

## Decision

- `committee-rails` 0.10 (committee 5.7) loads the shipped `config/contract/openapi.yaml` with
  strict reference validation. `spec/requests/contract_spec.rb` walks the main operations
  (success and error statuses) and asserts each response against the schema with
  `assert_response_schema_confirm`.
- A second example proves the check bites: a response with a required field removed must raise
  `Committee::InvalidResponse`. Without it, a parser that silently skipped 3.1 schemas would pass.
- Request bodies are validated by the app itself against the same document (`Aforo::Validator`),
  so committee's request validation is not wired into the app.
- `config/contract/*` are copies of the pinned spec; a spec fails if `openapi.yaml` drifts from
  `.aforo-spec/contract/openapi.yaml`.

## Consequences

- Good: every response shape in the walk is checked by an independent validator, in milliseconds,
  on every `ci` run, in addition to Schemathesis in the suite.
- Bad: committee does not run on every request spec, only on the dedicated walk: the flow specs
  also assert behaviours the schema cannot express (order, counts, headers), and running both on
  each call added noise without catching anything the walk and Schemathesis do not.

## Validation

`bundle exec rspec spec/requests/contract_spec.rb`.

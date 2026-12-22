# Aforo API Ruby on Rails — state

Last update: 2026-12-22 (wave 3: runtime image on the official ruby alpine base, 0 findings at every severity in the image, the tracked files and the lockfile, ZAP 0 High/Medium/Low (ADR 0007); SIGTERM drain on /readyz; ADR 0006 and YJIT accepted (decisions delegated by Miguel); earlier wave 2: Puma cluster with 4 workers and shared rate-limit state, ADR 0006; devcontainer and vhs done; earlier: docker phase D1-D5 run: conformance 379/379 on the image, ZAP 0 High, bench, Litestream; closure v1.1.1; contract 2.0.0, full conformance 379/379; ruby gates and fast conformance green on the closure checkout (in a Linux container); repo is PUBLIC)
Phase: F6 — Released 1.1.1 (contract 2.0.0); code closed 2026-12-16; Docker phase run 2026-12-17 (docs/docker-phase.md)

## Estado: CERRADO EN CÓDIGO (2026-12-16)

Código completo y verificado (rubocop, zeitwerk, brakeman, bundler-audit, 46 ejemplos RSpec con 96,84 % de líneas y conformidad rápida 273/273, en contenedor ruby:4.0.10 porque el PC principal no tiene Ruby; gitleaks y osv-scanner limpios). Lo que sigue solo lo puede hacer Miguel.

## Falta (Miguel)

- [x] ~~CI en Linux nativo~~ resuelto 2026-12-16: `make ci` nativo verde en el PC principal con Ruby 4.0.9 (319 tests, conformidad 273/273). Original: — `bundle install && make ci` en una máquina Linux con Ruby 4.0.10 — el PC principal no tiene Ruby ni WSL Ubuntu y no se usa Actions (aquí `make ci` completo no se ejecutó: los pasos Ruby y la conformidad corrieron por separado en un contenedor)
- [x] Linux (2026-12-22): `make setup && make ci` en verde sobre 4984eb3 en Ubuntu 24.04 (WSL2) con Ruby 4.0.10: 329 pruebas, 0 fallos, 0 omitidas; el hook pre-push ya es ejecutable
- [x] ~~Fase Docker D1-D5~~ hecha 2026-12-17 (docs/docker-phase.md): imagen 613 MB, Trivy 0 críticas y 0 altas con arreglo (48 altas de Debian sin arreglo publicado), conformidad completa 379/379 contra el contenedor, ZAP 0 altas/medias, bench (unos 75 RPS con p99 < 250 ms; el perfil fijo de 200 RPS no se alcanza con un proceso Puma), Litestream restaura en 134 ms.
- [x] ~~Decidir las altas de Debian sin arreglo~~ resuelto 2026-12-22. Accepted (decision delegated by Miguel, 2026-12-22): la imagen pasa a la base oficial `ruby:4.0.10-alpine3.25` (ADR 0007): Trivy 0 en todas las severidades (slim: 50 altas, 74 medias, 68 bajas), 455 MB frente a 574 MB, conformidad 379/379, estampida exacta, R1 200/s con p99 25,9 ms. Original: aceptar las altas o pasar a un runtime más pequeño
- [x] ~~Puma en cluster~~ hecho 2026-12-21 (ADR 0006, enmienda ADR 0002): 4 workers, ventanas del límite de tasa, marcas en vuelo y métricas compartidas en archivos; perfil R1 200 RPS × 3 min: 200,0/s con p99 50 y 26 ms (un proceso la misma tarde: p99 215 ms); techo de unos 270 RPS (1 proceso) a unos 600 (4 workers). ADR 0006 aceptado 2026-12-22: Accepted (decision delegated by Miguel, 2026-12-22), por las cifras medidas
- [x] ~~Devcontainer y grabación `vhs`~~ hechos 2026-12-21: `.devcontainer/` construido y verificado con el CLI de Dev Containers (RSpec 50/50 dentro), `docs/img/compose-up.gif`
- [x] ~~Decidir YJIT~~ resuelto 2026-12-22, enmendado el mismo día: YJIT apagado por defecto (`RUBY_YJIT_ENABLE=0`). Accepted (decision delegated by Miguel, 2026-12-22): en la imagen final, R1 200 RPS 3 min intercalado ×2, p99 29,5-33,4 ms con YJIT frente a 24,1-25,4 ms sin él y pico +33 MiB; no compensa (ADR 0006, enmienda YJIT). La primera decisión (mantenerlo) se basaba en una medición inconclusa
- [x] ~~Revisión independiente pendiente~~ resuelto 2026-12-16: revisión gentle-ai `review-302d0adc58cf7e33` aprobada (4 lentes; solo hallazgos consultivos). Original: — la lanza la sesión padre; este repo no incluye `docs/review/independent-review-*.md` — la revisión debe venir de un revisor distinto
- [ ] Preparación de publicación: licencia (MIT o Apache-2.0), reescribir historial o publicar sin historial — ver odd/tasks/public-prep.md P4-P6 — la visibilidad y la licencia son decisión de Miguel (el repo ya es PUBLIC; no se cambió)
- [ ] Revisar los ADR 0001-0005 marcados revisable-por-miguel — comprobar que cada línea de estado dice accepted o el cambio pedido — son decisiones de Miguel (T9)
- [ ] Decidir si se abre el issue de la spec sobre capacidad de la lista de espera (docs/reviews/README.md A6) — decisión de Miguel

## Blocked
none

## Next step
- Miguel's decisions above.

## Bigger improvements found (not done; proposals)
- ~~`App#drain!` is never called~~ done 2026-12-22 (wave 3): `Aforo::Drain` takes over the Puma master's
  SIGTERM; `/readyz` answers 503 `draining` for AFORO_DRAIN_SECONDS (5 in compose) in every worker
  (flag in the shared store), then Puma's graceful stop runs; a second SIGTERM skips the wait.
- argon2 slots (3 per process): measured 2026-12-22 with 4 workers and a 40-user login storm (every
  request one hash): peak 652 MiB of 1 GiB, no 429, no OOM. No global cap (it would only add
  queueing). Revisit if WEB_CONCURRENCY grows past 4 or mem_limit shrinks; not measured: the storm
  on top of the R1 profile at the same time.
- The shared state file is local to one machine: a second host would need a networked store
  (Redis or the database); out of scope for the one-container twin (ADR 0006 "Revisit when").
- yabeda-prometheus 0.9 pins prometheus-client below 5, which is why the `cgi` gem is needed on
  Ruby 4.0; drop it when yabeda-prometheus allows prometheus-client 5.

## Blocks
| Block | Content | Status | Verify |
|---|---|---|---|
| B1 | Full Aforo contract 2.0.0 in Ruby on Rails on SQLite, green on the conformance suite | done (379/379, v1.1.0) | `python scripts/run_ci.py ci && python scripts/run_ci.py e2e` |
| DP | Docker phase (image, compose, ZAP, Linux bench, Litestream in the image, devcontainer, vhs) | done | `odd/tasks/docker-phase.md` |
| W2 | Wave 2: Puma cluster with shared rate-limit state (ADR 0006) | done | `python scripts/docker_bench.py --workers 4 --duration 3m` |
| W3 | Wave 3: every vulnerability fixed (alpine base, ADR 0007), SIGTERM drain, CORP header, delegated decisions | done | `odd/tasks/docker-phase.md` W3-* |

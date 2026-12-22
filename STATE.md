# Aforo API Ruby on Rails — state

Last update: 2026-12-21 (wave 2: Puma cluster with 4 workers and shared rate-limit state, ADR 0006; devcontainer and vhs done; earlier: docker phase D1-D5 run: conformance 379/379 on the image, ZAP 0 High, bench, Litestream; closure v1.1.1; contract 2.0.0, full conformance 379/379; ruby gates and fast conformance green on the closure checkout (in a Linux container); repo is PUBLIC)
Phase: F6 — Released 1.1.1 (contract 2.0.0); code closed 2026-12-16; Docker phase run 2026-12-17 (docs/docker-phase.md)

## Estado: CERRADO EN CÓDIGO (2026-12-16)

Código completo y verificado (rubocop, zeitwerk, brakeman, bundler-audit, 46 ejemplos RSpec con 96,84 % de líneas y conformidad rápida 273/273, en contenedor ruby:4.0.10 porque el PC principal no tiene Ruby; gitleaks y osv-scanner limpios). Lo que sigue solo lo puede hacer Miguel.

## Falta (Miguel)

- [x] ~~CI en Linux nativo~~ resuelto 2026-12-16: `make ci` nativo verde en el PC principal con Ruby 4.0.9 (319 tests, conformidad 273/273). Original: — `bundle install && make ci` en una máquina Linux con Ruby 4.0.10 — el PC principal no tiene Ruby ni WSL Ubuntu y no se usa Actions (aquí `make ci` completo no se ejecutó: los pasos Ruby y la conformidad corrieron por separado en un contenedor)
- [x] ~~Fase Docker D1-D5~~ hecha 2026-12-17 (docs/docker-phase.md): imagen 613 MB, Trivy 0 críticas y 0 altas con arreglo (48 altas de Debian sin arreglo publicado), conformidad completa 379/379 contra el contenedor, ZAP 0 altas/medias, bench (unos 75 RPS con p99 < 250 ms; el perfil fijo de 200 RPS no se alcanza con un proceso Puma), Litestream restaura en 134 ms.
- [ ] Decidir: aceptar las altas de Debian sin arreglo (48 el 2026-12-17, 50 en el reescaneo del 2026-12-21; 0 críticas, 0 altas con arreglo) o pasar a un runtime más pequeño — decisión de Miguel (la imagen no cambió de base en la ola 2; ZAP sigue en 0 altas y 0 medias)
- [x] ~~Puma en cluster~~ hecho 2026-12-21 (ADR 0006, enmienda ADR 0002): 4 workers, ventanas del límite de tasa, marcas en vuelo y métricas compartidas en archivos; perfil R1 200 RPS × 3 min: 200,0/s con p99 50 y 26 ms (un proceso la misma tarde: p99 215 ms); techo de unos 270 RPS (1 proceso) a unos 600 (4 workers). Revisar el ADR 0006 (revisable-por-miguel)
- [x] ~~Devcontainer y grabación `vhs`~~ hechos 2026-12-21: `.devcontainer/` construido y verificado con el CLI de Dev Containers (RSpec 50/50 dentro), `docs/img/compose-up.gif`
- [ ] Decidir YJIT: con 4 workers no da ganancia medible (p99 25,8 vs 25,7 ms a 200 RPS; 660 vs 548 ms a 400) y cuesta unos 70 MiB más; la hoja lo pide, así que sigue activo. Propuesta: mantenerlo y volver a medir en una máquina sin otras pilas — decisión de Miguel
- [x] ~~Revisión independiente pendiente~~ resuelto 2026-12-16: revisión gentle-ai `review-302d0adc58cf7e33` aprobada (4 lentes; solo hallazgos consultivos). Original: — la lanza la sesión padre; este repo no incluye `docs/review/independent-review-*.md` — la revisión debe venir de un revisor distinto
- [ ] Preparación de publicación: licencia (MIT o Apache-2.0), reescribir historial o publicar sin historial — ver odd/tasks/public-prep.md P4-P6 — la visibilidad y la licencia son decisión de Miguel (el repo ya es PUBLIC; no se cambió)
- [ ] Revisar los ADR 0001-0005 marcados revisable-por-miguel — comprobar que cada línea de estado dice accepted o el cambio pedido — son decisiones de Miguel (T9)
- [ ] Decidir si se abre el issue de la spec sobre capacidad de la lista de espera (docs/reviews/README.md A6) — decisión de Miguel

## Blocked
none

## Next step
- Miguel's decisions above.

## Bigger improvements found (not done; proposals)
- `App#drain!` is never called, so `/readyz` never answers `draining`: wire it to Puma's shutdown
  hooks (`before_worker_shutdown` / on stop) if a load balancer should stop routing before a
  restart, or delete the branch. Needs a decision on the drain behaviour; no contract text covers it.
- The argon2 slots (3) are per process: 4 workers allow 12 hashes at once (about 230 MiB). Fine
  under the 1 GiB limit; if workers grow, size the slots from `WEB_CONCURRENCY`.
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

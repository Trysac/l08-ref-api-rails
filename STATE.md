# Aforo API Ruby on Rails — state

Last update: 2026-12-16 (closure v1.1.1; contract 2.0.0, full conformance 379/379; ruby gates and fast conformance green on the closure checkout (in a Linux container); repo is PUBLIC)
Phase: F6 — Released 1.1.1 (contract 2.0.0); code closed 2026-12-16; Docker phase waits on Miguel

## Estado: CERRADO EN CÓDIGO (2026-12-16)

Código completo y verificado (rubocop, zeitwerk, brakeman, bundler-audit, 46 ejemplos RSpec con 96,84 % de líneas y conformidad rápida 273/273, en contenedor ruby:4.0.10 porque el PC principal no tiene Ruby; gitleaks y osv-scanner limpios). Lo que sigue solo lo puede hacer Miguel.

## Falta (Miguel)

- [x] ~~CI en Linux nativo~~ resuelto 2026-12-16: `make ci` nativo verde en el PC principal con Ruby 4.0.9 (319 tests, conformidad 273/273). Original: — `bundle install && make ci` en una máquina Linux con Ruby 4.0.10 — el PC principal no tiene Ruby ni WSL Ubuntu y no se usa Actions (aquí `make ci` completo no se ejecutó: los pasos Ruby y la conformidad corrieron por separado en un contenedor)
- [ ] Fase Docker D1-D5 (imagen, compose, ZAP, bench Linux con YJIT, Litestream en la imagen) — `odd/tasks/docker-phase.md` — requiere la autorización de Docker de Miguel
- [x] ~~Revisión independiente pendiente~~ resuelto 2026-12-16: revisión gentle-ai `review-302d0adc58cf7e33` aprobada (4 lentes; solo hallazgos consultivos). Original: — la lanza la sesión padre; este repo no incluye `docs/review/independent-review-*.md` — la revisión debe venir de un revisor distinto
- [ ] Preparación de publicación: licencia (MIT o Apache-2.0), reescribir historial o publicar sin historial — ver odd/tasks/public-prep.md P4-P6 — la visibilidad y la licencia son decisión de Miguel (el repo ya es PUBLIC; no se cambió)
- [ ] Revisar los ADR 0001-0005 marcados revisable-por-miguel — comprobar que cada línea de estado dice accepted o el cambio pedido — son decisiones de Miguel (T9)
- [ ] Decidir si se abre el issue de la spec sobre capacidad de la lista de espera (docs/reviews/README.md A6) — decisión de Miguel

## Blocked
none

## Next step
- Docker phase D1-D5 when authorized (listed under Falta).

## Blocks
| Block | Content | Status | Verify |
|---|---|---|---|
| B1 | Full Aforo contract 2.0.0 in Ruby on Rails on SQLite, green on the conformance suite | done (379/379, v1.1.0) | `python scripts/run_ci.py ci && python scripts/run_ci.py e2e` |
| DP | Docker phase (image, compose, ZAP, Linux bench, Litestream in the image) | needs-miguel | `odd/tasks/docker-phase.md` |

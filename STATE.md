# Aforo API Ruby on Rails — state

Last update: 2026-12-17 (docker phase D1-D5 run: conformance 379/379 on the image, ZAP 0 High, bench, Litestream; closure v1.1.1; contract 2.0.0, full conformance 379/379; ruby gates and fast conformance green on the closure checkout (in a Linux container); repo is PUBLIC)
Phase: F6 — Released 1.1.1 (contract 2.0.0); code closed 2026-12-16; Docker phase run 2026-12-17 (docs/docker-phase.md)

## Estado: CERRADO EN CÓDIGO (2026-12-16)

Código completo y verificado (rubocop, zeitwerk, brakeman, bundler-audit, 46 ejemplos RSpec con 96,84 % de líneas y conformidad rápida 273/273, en contenedor ruby:4.0.10 porque el PC principal no tiene Ruby; gitleaks y osv-scanner limpios). Lo que sigue solo lo puede hacer Miguel.

## Falta (Miguel)

- [x] ~~CI en Linux nativo~~ resuelto 2026-12-16: `make ci` nativo verde en el PC principal con Ruby 4.0.9 (319 tests, conformidad 273/273). Original: — `bundle install && make ci` en una máquina Linux con Ruby 4.0.10 — el PC principal no tiene Ruby ni WSL Ubuntu y no se usa Actions (aquí `make ci` completo no se ejecutó: los pasos Ruby y la conformidad corrieron por separado en un contenedor)
- [x] ~~Fase Docker D1-D5~~ hecha 2026-12-17 (docs/docker-phase.md): imagen 613 MB, Trivy 0 críticas y 0 altas con arreglo (48 altas de Debian sin arreglo publicado), conformidad completa 379/379 contra el contenedor, ZAP 0 altas/medias, bench (unos 75 RPS con p99 < 250 ms; el perfil fijo de 200 RPS no se alcanza con un proceso Puma), Litestream restaura en 134 ms.
- [ ] Decidir: aceptar las 48 altas de Debian sin arreglo o pasar a un runtime más pequeño; y si el perfil de 200 RPS exige Puma en cluster (requiere mover los límites de tasa a un almacén compartido, ADR 0002) — decisión de Miguel
- [ ] Devcontainer y grabación `vhs` de `docker compose up` (D5, no hechos)
- [x] ~~Revisión independiente pendiente~~ resuelto 2026-12-16: revisión gentle-ai `review-302d0adc58cf7e33` aprobada (4 lentes; solo hallazgos consultivos). Original: — la lanza la sesión padre; este repo no incluye `docs/review/independent-review-*.md` — la revisión debe venir de un revisor distinto
- [ ] Preparación de publicación: licencia (MIT o Apache-2.0), reescribir historial o publicar sin historial — ver odd/tasks/public-prep.md P4-P6 — la visibilidad y la licencia son decisión de Miguel (el repo ya es PUBLIC; no se cambió)
- [ ] Revisar los ADR 0001-0005 marcados revisable-por-miguel — comprobar que cada línea de estado dice accepted o el cambio pedido — son decisiones de Miguel (T9)
- [ ] Decidir si se abre el issue de la spec sobre capacidad de la lista de espera (docs/reviews/README.md A6) — decisión de Miguel

## Blocked
none

## Next step
- Miguel's decisions above; devcontainer and vhs recording.

## Blocks
| Block | Content | Status | Verify |
|---|---|---|---|
| B1 | Full Aforo contract 2.0.0 in Ruby on Rails on SQLite, green on the conformance suite | done (379/379, v1.1.0) | `python scripts/run_ci.py ci && python scripts/run_ci.py e2e` |
| DP | Docker phase (image, compose, ZAP, Linux bench, Litestream in the image) | done (devcontainer and vhs pending) | `odd/tasks/docker-phase.md` |

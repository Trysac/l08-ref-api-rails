# Miguel checklist — L08 Aforo API Ruby on Rails

## Estado: CERRADO EN CÓDIGO (2026-12-16)

Código completo y verificado (rubocop, zeitwerk, brakeman, bundler-audit, 46 ejemplos RSpec con 96,84 % de líneas y conformidad rápida 273/273, en contenedor ruby:4.0.10 porque el PC principal no tiene Ruby; gitleaks y osv-scanner limpios). Lo que sigue solo lo puede hacer Miguel.

## Falta (Miguel)

- [x] CI en Linux nativo — `make setup && make ci` en verde el 2026-12-22 sobre 4984eb3 (clon limpio, Ubuntu 24.04 en WSL2, Ruby 4.0.10): 329 pruebas (56 RSpec + 273 de conformidad), 0 fallos, 0 omitidas
- [ ] Fase Docker D1-D5 (imagen, compose, ZAP, bench Linux con YJIT, Litestream en la imagen) — `odd/tasks/docker-phase.md` — requiere la autorización de Docker de Miguel
- [ ] Revisión independiente pendiente — la lanza la sesión padre; este repo no incluye `docs/review/independent-review-*.md` — la revisión debe venir de un revisor distinto
- [ ] Preparación de publicación: licencia (MIT o Apache-2.0), reescribir historial o publicar sin historial — ver odd/tasks/public-prep.md P4-P6 — la visibilidad y la licencia son decisión de Miguel (el repo ya es PUBLIC; no se cambió)
- [ ] Revisar los ADR 0001-0005 marcados revisable-por-miguel — comprobar que cada línea de estado dice accepted o el cambio pedido — son decisiones de Miguel (T9)
- [ ] Decidir si se abre el issue de la spec sobre capacidad de la lista de espera (docs/reviews/README.md A6) — decisión de Miguel

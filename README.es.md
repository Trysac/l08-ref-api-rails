# Aforo API · Ruby on Rails

[English](README.md)

> **El contrato aún no es público.** Vive con su suite de conformidad en `r1-aforo-spec`, por ahora un repositorio
> privado: sus enlaces dan 404, y los comandos que lo descargan (`make setup`, los perfiles de conformidad) solo
> le funcionan al dueño. Los resultados de abajo salen de corridas locales, con su evidencia en este repositorio.

![conformance](https://img.shields.io/badge/aforo%20conformance-379%2F379-brightgreen)
![coverage](https://img.shields.io/badge/coverage-96%25-brightgreen)
![ruby](https://img.shields.io/badge/ruby-4.0-red)
![rails](https://img.shields.io/badge/rails-8.1-red)
![license](https://img.shields.io/badge/license-MIT-blue)

Una API de reservas para eventos con aforo limitado (charlas, talleres, salas) que nunca vende un
asiento que no tiene. Implementa el [contrato Aforo 2.0.0](https://github.com/Trysac/r1-aforo-spec)
(OpenAPI 3.1, 45 operaciones) sobre Rails 8.1 y la califica la suite de conformidad de caja negra
de la familia. Es el gemelo de R1 de **una persona, cero infraestructura**: SQLite es la base de
datos de producción, Solid Queue envía los webhooks dentro de Puma y todo el servicio es un
contenedor y un volumen de archivos SQLite (un proceso Puma en Windows; cuatro workers en la imagen
Linux, ADR 0006). Es la respuesta honesta a "¿cuándo no necesito PostgreSQL?", con la
estampida de 300 clientes como prueba.

## Resultados

| Verificación | Resultado | Evidencia |
|---|---|---|
| Conformidad, perfil completo (aceptación, seguridad, webhooks, carrera, Schemathesis con 500 ejemplos por operación, Newman) | **379 / 379** | [`evidence/`](evidence/) |
| Conformidad, perfil rápido (cada `ci`) | 273 / 273 | `devlog/ci.jsonl` |
| RSpec: flujos de petición, jobs del outbox, núcleo, recorrido de contrato con committee, carrera de 50 hilos contra un Puma real | 39 / 39 | `make test` |
| Cobertura de líneas (SimpleCov) | 96,5 % (umbral 85 %) | `coverage/` |
| RuboCop (rails-omakase + rubocop-rspec) · Brakeman · bundler-audit · Zeitwerk | 0 ofensas · 0 avisos · 0 avisos de seguridad · ok | `make ci` |
| Informe de políticas por endpoint (u709): rutas cuya autenticación no coincide con el contrato | 0 de 49 | [`docs/endpoint-policies.md`](docs/endpoint-policies.md) |

### La estampida de 300 usuarios sobre SQLite

`make bench` suelta 300 clientes a la vez (un asiento cada uno) contra la app en marcha, cinco
rondas ([ADR 0001](docs/adr/0001-sqlite-in-production-measured-limits.md)):

| Escenario | p50 | p99 | 5xx (timeouts busy contados) | Invariantes |
|---|---|---|---|---|
| 300 clientes, un evento de 50 asientos | ≈ 1,9 s | ≈ 2,9 s | 0 | exactas: 50 confirmadas, 25 en espera, 225 llenas |
| los mismos 300 clientes en 300 eventos (línea base solo escrituras) | ≈ 2,2 s | ≈ 4,3 s | 0 | exactas |

Cada reserva es una transacción `BEGIN IMMEDIATE` (lo que Rails 8.1 hace por defecto con SQLite,
verificado en el adaptador), así que toma el cerrojo de escritura desde su primera sentencia: no
hay actualizaciones perdidas, ni bucle de reintentos, ni `storage-busy`. La cola de latencia es la
fila de escrituras: la corrida repartida es más lenta porque las 300 peticiones escriben una
reserva, mientras que 225 de las de la estampida son rechazos baratos. Ruby 4.0 corre sin YJIT en
Windows; la imagen Linux lo incluye pero lo deja apagado (`RUBY_YJIT_ENABLE=1` lo activa; ADR 0006:
sin mejora medida de p99 en el perfil R1).

### Operación, medida

| Métrica (ficha, sección 11) | Valor |
|---|---|
| Contenedores para correrlo | 1 (Puma con Solid Queue dentro; sin servidor de base de datos ni de caché) |
| Archivos de datos tras la semilla, 10 eventos y 200 reservas | 8,05 MB (primaria + cola) |
| Réplica Litestream de esos datos (directorio local) | 1,37 MB |
| Restauración desde Litestream, verificada con conteos y un hash de cada fila | 70 ms |

Datos en [`docs/measurements/`](docs/measurements/).

## Arranque en 3 comandos

Ruby 4.0 (por usuario, con el DevKit MSYS2 en Windows), Python 3 y `uv` para la suite. Sin Docker.

```bash
make setup           # bundle en vendor/bundle, fija r1-aforo-spec v2.0.0, instala la suite
make up              # API en modo test en 127.0.0.1:20880 (SQLite)
make e2e             # perfil completo de conformidad contra dos instancias nuevas
```

Sin `make`: `python scripts/run_ci.py ci | e2e | eval | load`.

| Puerto (127.0.0.1) | Uso |
|---|---|
| 20880 | API en modo test (`make up`, objetivo de conformidad) |
| 20881 | instancia de sondeo sin modo test (`--non-test-target`) |
| 20885-20892 | mediciones y la carrera de RSpec |

## Arquitectura

```mermaid
flowchart LR
  c[cliente] --> p[Puma 5 hilos: rutas + before_actions = la precedencia del contrato]
  p --> u[controladores: 404, 403, 400, 422, 428/412, 409]
  u -->|BEGIN IMMEDIATE| db[(SQLite primaria, WAL)]
  u -->|tras el commit| q[(SQLite cola: Solid Queue)]
  q --> j[WebhookPumpJob en Puma, 4 hilos]
  j -->|POST firmado HMAC, guarda SSRF por intento| hook[receptores de webhooks]
  db -.-> ls[Litestream] -.-> bk[/réplica local/]
```

- `config/routes.rb`: la tabla de rutas, con la política de cada operación en sus valores por defecto.
- `app/controllers`: la canalización (`ApplicationController`) y los casos de uso.
- `app/jobs`: la bomba del outbox y el barrido periódico.
- `lib/aforo`: núcleo sin framework: carga del contrato y validador JSON Schema, problemas,
  reglas, marcas de tiempo, JSON Patch, CSV, iCalendar, tokens ES256, argon2id, firmador, caja de
  secretos, SSRF.
- `bin/aforo`: prepara las bases, carga la semilla en modo test y arranca Puma; `keygen`, `policies`.

## Decisiones

| ADR | Decisión |
|---|---|
| [0001](docs/adr/0001-sqlite-in-production-measured-limits.md) | SQLite en producción; transacciones IMMEDIATE como estrategia de concurrencia, límites medidos |
| [0002](docs/adr/0002-own-pipeline-in-a-rails-api.md) | La canalización del contrato en una API Rails, y qué reemplaza las piezas estándar |
| [0003](docs/adr/0003-solid-queue-instead-of-redis-and-sidekiq.md) | Solid Queue en Puma en lugar de Redis y Sidekiq; sin Solid Cache |
| [0004](docs/adr/0004-committee-the-spec-validates-every-test.md) | Committee: el contrato valida las pruebas |
| [0005](docs/adr/0005-toolchain-tests-and-operations.md) | Toolchain, pila de pruebas y valores de operación |
| [0006](docs/adr/0006-puma-cluster-with-shared-limits-in-sqlite.md) | Puma en modo cluster (4 workers) con las ventanas del límite de tasa en un SQLite compartido (enmienda 0002) |

## Cómo se construyó

Todo el código y la documentación los escribió un agente de IA (Claude) en una sesión (100 %
generado), a partir de las fichas R1, el contrato y el oráculo de referencia de la spec. Cada paso
queda en [`devlog/`](devlog/) (tokens, tiempo, errores): ver
[`docs/development-report.md`](docs/development-report.md). Las revisiones independientes y su
resolución están en [`docs/reviews/`](docs/reviews/); cada requisito de la ficha y su estado, en
[`docs/sheet-coverage.md`](docs/sheet-coverage.md). El dueño revisa los ADR marcados
`revisable-por-miguel`.

## Limitaciones

- Un proceso en Windows: el modo cluster de Puma necesita `fork`. La imagen Linux corre 4 workers
  (`WEB_CONCURRENCY`, ADR 0006) y comparte entre ellos las ventanas del límite de tasa, las marcas en
  vuelo y las métricas mediante archivos; las escrituras siguen serializadas en SQLite, que es justo
  lo que este gemelo mide. Una sola máquina: el archivo de estado es local; un segundo host
  necesitaría un almacén en red.
- En esta edición cliente de Windows la cola de conexiones pendientes está limitada a unas 200, así
  que una ráfaga de 300 conexiones simultáneas puede ver algunas conexiones rechazadas antes de que
  Puma las acepte; el benchmark las reporta aparte (ADR 0001). La imagen, las cifras en Linux con
  YJIT y ZAP son la fase Docker ([`odd/tasks/docker-phase.md`](odd/tasks/docker-phase.md)).
- No se corren pruebas de mutación (`mutant` requiere registrar una licencia); ver ADR 0005.
- Sin despliegue público: la API es una demo local (ficha R1).

## Trabaja conmigo

¿Necesitas un backend Rails que siga siendo simple y aguante, o una segunda opinión sobre cuándo
basta SQLite? Mira el [hub del portafolio](https://github.com/Trysac).

## Cómo verificar

Requisitos: Ruby 4.0.10 (por usuario, con el DevKit de MSYS2 en Windows), Python 3 y `uv`, Node 24 y `make`. ¿Sin Ruby en la máquina? Usa un contenedor `ruby:4.0.10` para los pasos Ruby.

```bash
make setup   # bundle install en vendor/bundle, clona r1-aforo-spec en la etiqueta fijada dentro de .aforo-spec, hook pre-push
make ci      # rubocop, zeitwerk, brakeman, bundler-audit, RSpec con umbral del 85 %, conformidad rápida, gitleaks
```

Esperado: `make ci` termina con `conclusion: success`; el perfil rápido de conformidad da 273 aprobadas, 0 fallidas. Notas: en Windows la capa Hurl pasa unas 65 rutas a `hurl`; con una ruta de clon larga `hurl.cmd` supera el límite de 8191 caracteres de `cmd.exe`, así que pon `hurl.exe` (de `.aforo-spec/node_modules/@orangeopensource/hurl/dist`) en el `PATH` y aparta los shims `.cmd`. Con la app dentro de un contenedor, ejecuta la suite con `--receiver-host 0.0.0.0 --receiver-url http://host.docker.internal:29101` para que los webhooks lleguen al host.

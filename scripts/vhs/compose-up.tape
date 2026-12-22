# docker compose up of the one-service stack (docker phase D5). Run from the repo root inside the
# image built from scripts/vhs/Dockerfile; the stack is torn down again off camera.
Output docs/img/compose-up.gif
Output tmp/compose-up.txt
Set Shell bash
Set FontSize 15
Set Width 1280
Set Height 640
Set TypingSpeed 35ms
Hide
Type "docker compose down -v >/dev/null 2>&1; clear" Enter
Sleep 2s
Show
Type "docker compose up -d --wait" Enter
Wait+Screen@180s /Healthy/
Sleep 1s
Type "docker compose ps --format 'table {{.Name}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'" Enter
Sleep 4s
Hide
Type "docker compose down -v" Enter
Sleep 8s

# Puma for the Aforo API (sheet section 9). One process: Windows has no fork, and SQLite
# serializes writes anyway; 5 threads serve requests and Solid Queue runs inside the same process
# in async mode (threads), so the whole service is one process and two SQLite files.
threads_count = Integer(ENV.fetch("RAILS_MAX_THREADS", 5))
threads threads_count, threads_count
# An explicit accept backlog: 300 simultaneous connects (the stampede) overflow the default on Windows.
bind "tcp://#{ENV.fetch('AFORO_ADDR', '127.0.0.1')}:#{ENV.fetch('AFORO_PORT', 8080)}?backlog=2048"
environment ENV.fetch("RAILS_ENV", "production")
# Bodies above 1 MiB are refused by Puma before they reach the disk; the contract's 64 KiB
# limit (a 413 problem) is the app's (review S5).
http_content_length_limit 1_048_576
plugin :solid_queue
solid_queue_mode :async
pidfile ENV["PIDFILE"] if ENV["PIDFILE"]

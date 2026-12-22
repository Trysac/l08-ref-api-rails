# Puma for the Aforo API (sheet section 9). 5 threads per process serve requests.
# One process by default: Windows has no fork. On Linux WEB_CONCURRENCY > 1 runs Puma's cluster
# mode (ADR 0006, amending ADR 0002): bin/aforo has already loaded the app, the workers fork from
# it, and the rate-limit windows, in-flight markers and metrics are shared through files.
# Solid Queue runs inside Puma in async mode (threads; ADR 0003): in cluster mode it starts once,
# in the master process, not in every worker.
threads_count = Integer(ENV.fetch("RAILS_MAX_THREADS", 5))
threads threads_count, threads_count
workers_count = Integer(ENV.fetch("WEB_CONCURRENCY", 0), exception: false).to_i
if workers_count > 1 && Process.respond_to?(:fork)
  workers workers_count
  preload_app!
end
# An explicit accept backlog: 300 simultaneous connects (the stampede) overflow the default on Windows.
bind "tcp://#{ENV.fetch('AFORO_ADDR', '127.0.0.1')}:#{ENV.fetch('AFORO_PORT', 8080)}?backlog=2048"
environment ENV.fetch("RAILS_ENV", "production")
# Bodies above 1 MiB are refused by Puma before they reach the disk; the contract's 64 KiB
# limit (a 413 problem) is the app's (review S5).
http_content_length_limit 1_048_576
plugin :solid_queue
solid_queue_mode :async
pidfile ENV["PIDFILE"] if ENV["PIDFILE"]

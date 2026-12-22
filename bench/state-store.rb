# ADR 0006 evidence: the cost of one rate-limit hit in each SharedState store.
#   ruby bench/state-store.rb [hits_per_process] [processes...]
# One process measures the memory store and the SQLite store; with fork (Linux) it also runs
# N processes hitting the same SQLite file at once, as Puma workers do, and checks the count.
require "json"
require "tmpdir"
require_relative "../lib/aforo/shared_state"

hits = Integer(ARGV[0] || 20_000)
procs = (ARGV[1..] || []).map { |x| Integer(x) }
procs = [ 2, 4, 8 ] if procs.empty?
path = File.join(Dir.tmpdir, "aforo-state-bench.sqlite3")
mono = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
results = []

measure = lambda do |store|
  t0 = mono.call
  hits.times { |i| store.hit("user:u#{i % 900}", mono.call, 1_000_000, 60) }
  mono.call - t0
end

[ [ "memory", Aforo::SharedState::MemoryStore.new ], [ "sqlite", Aforo::SharedState::SqliteStore.new(path) ] ].each do |name, store|
  Aforo::SharedState::SqliteStore.wipe(path)
  seconds = measure.call(store)
  results << { store: name, processes: 1, hits: hits, seconds: seconds.round(3), usPerHit: (seconds * 1e6 / hits).round(1) }
  store.close
end

if Process.respond_to?(:fork)
  procs.each do |n|
    Aforo::SharedState::SqliteStore.wipe(path)
    t0 = mono.call
    pids = Array.new(n) { fork { store = Aforo::SharedState::SqliteStore.new(path); hits.times { store.hit("ip:same", mono.call, 10**9, 600) }; exit!(0) } }
    pids.each { |pid| Process.wait(pid) }
    seconds = mono.call - t0
    probe = Aforo::SharedState::SqliteStore.new(path)
    used = probe.hit("ip:same", mono.call, 10**9, 600).last - 1
    probe.close
    results << { store: "sqlite", processes: n, hits: n * hits, seconds: seconds.round(3),
                 hitsPerSecond: (n * hits / seconds).round, counted: used, exact: used == n * hits }
  end
end
puts JSON.pretty_generate(results)
Aforo::SharedState::SqliteStore.wipe(path) rescue nil # Windows keeps the open file locked

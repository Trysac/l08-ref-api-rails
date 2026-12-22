require "sqlite3"

module Aforo
  # Where the rate-limit windows and the idempotency in-flight markers live (ADR 0006, amending
  # ADR 0002). One Puma process keeps them in memory; Puma's cluster mode (WEB_CONCURRENCY > 1)
  # needs one copy for every worker, so they move to a small SQLite file next to the database.
  # Both stores answer the same three questions:
  #   hit(key, now, quota, window) -> [start, used]   used counts up to quota + 1 (over the quota = refused)
  #   claim(key, now) -> true when this caller took the marker
  #   release(key), clear, size
  #   drain! / draining?: the shutdown flag behind /readyz (one SIGTERM reaches the Puma master only)
  # `now` is CLOCK_MONOTONIC in seconds, which is one clock for every process of the machine.
  module SharedState
    # A claim older than this is a marker left by a worker that died mid-request.
    STALE_CLAIM_SECONDS = 300
    SWEEP_EVERY = 60

    def self.build(settings)
      settings.shared_state? ? SqliteStore.new(settings.state_db_path) : MemoryStore.new
    end

    class MemoryStore
      def initialize
        @windows = {}
        @claims = {}
        @lock = Mutex.new
        @last_sweep = nil
        @draining = false
      end

      def hit(key, now, quota, window)
        @lock.synchronize do
          sweep(now)
          start, used = @windows.fetch(key, [ now, 0, window ])
          start, used = now, 0 if now - start >= window
          used = [ used + 1, quota + 1 ].min
          @windows[key] = [ start, used, window ]
          [ start, used ]
        end
      end

      def claim(key, now)
        @lock.synchronize do
          at = @claims[key]
          return false if at && now - at < STALE_CLAIM_SECONDS
          @claims[key] = now
          true
        end
      end

      def release(key) = @lock.synchronize { @claims.delete(key) }
      # No lock: a boolean store is safe from a signal handler's thread.
      def drain! = @draining = true
      def draining? = @draining
      def close = nil
      def clear = @lock.synchronize { @windows.clear && @claims.clear }
      def size = @windows.size

      private

      # Expired windows go at most once a minute; each entry keeps its own length (invite: 600 s).
      def sweep(now)
        @last_sweep ||= now
        return if now - @last_sweep < SWEEP_EVERY
        @last_sweep = now
        @windows.delete_if { |_, (start, _, window)| now - start >= window }
      end
    end

    # One SQLite file shared by the Puma workers of one machine. Its content is as ephemeral as the
    # in-memory store's (bin/aforo deletes it at boot), so it runs with synchronous=OFF: no fsync,
    # a hit is one short write transaction. One connection per process, opened lazily and again
    # after a fork, behind a mutex (a statement takes microseconds; the busy handler releases the GVL).
    class SqliteStore
      SCHEMA = <<~SQL.freeze
        CREATE TABLE IF NOT EXISTS windows (k TEXT PRIMARY KEY, start REAL NOT NULL, used INTEGER NOT NULL, win REAL NOT NULL) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS claims (k TEXT PRIMARY KEY, at REAL NOT NULL) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS flags (k TEXT PRIMARY KEY) WITHOUT ROWID;
      SQL
      # Every SET expression reads the row as it was, so the reset test is the same in both columns.
      HIT = <<~SQL.freeze
        INSERT INTO windows (k, start, used, win) VALUES (:k, :now, 1, :win)
        ON CONFLICT (k) DO UPDATE SET
          start = CASE WHEN :now - start >= win THEN :now ELSE start END,
          used = CASE WHEN :now - start >= win THEN 1 ELSE MIN(used + 1, :quota + 1) END,
          win = :win
        RETURNING start, used
      SQL
      CLAIM = <<~SQL.freeze
        INSERT INTO claims (k, at) VALUES (:k, :now)
        ON CONFLICT (k) DO UPDATE SET at = :now WHERE :now - at >= :stale
      SQL

      attr_reader :path

      def initialize(path)
        @path = path
        @lock = Mutex.new
        @pid = nil
        @db = nil
        @last_sweep = nil
      end

      # bin/aforo calls this once, before Puma forks: the file holds nothing worth keeping.
      def self.wipe(path) = [ "", "-wal", "-shm" ].each { |s| File.delete(path + s) if File.exist?(path + s) }

      def hit(key, now, quota, window)
        run do |db|
          sweep(db, now)
          row = db.execute(HIT, { "k" => key, "now" => now, "quota" => quota, "win" => window.to_f }).first
          [ row[0], row[1] ]
        end
      end

      def claim(key, now)
        run do |db|
          db.execute(CLAIM, { "k" => key, "now" => now, "stale" => STALE_CLAIM_SECONDS })
          db.changes == 1
        end
      end

      # bin/aforo closes the master's handle before Puma forks (test mode's reset opens it): the
      # sqlite3 gem refuses writable handles inherited across a fork.
      def close = @lock.synchronize { @db&.close if @pid == Process.pid; @db = nil }

      def release(key) = run { |db| db.execute("DELETE FROM claims WHERE k = ?", [ key ]) }
      # The master writes it on SIGTERM; every worker's /readyz reads it. `clear` keeps it.
      def drain! = run { |db| db.execute("INSERT OR IGNORE INTO flags (k) VALUES ('draining')") }
      def draining? = run { |db| !db.get_first_value("SELECT 1 FROM flags WHERE k = 'draining'").nil? }
      def clear = run { |db| db.execute_batch("DELETE FROM windows; DELETE FROM claims;") }
      def size = run { |db| db.get_first_value("SELECT count(*) FROM windows") }

      private

      def run
        @lock.synchronize { yield connection }
      end

      def connection
        return @db if @db && @pid == Process.pid
        @db = SQLite3::Database.new(path)
        @pid = Process.pid
        @db.busy_handler_timeout = 5000
        @db.execute("PRAGMA journal_mode = WAL")
        @db.execute("PRAGMA synchronous = OFF")
        @db.execute_batch(SCHEMA)
        @db
      end

      def sweep(db, now)
        @last_sweep ||= now
        return if now - @last_sweep < SWEEP_EVERY
        @last_sweep = now
        db.execute("DELETE FROM windows WHERE ? - start >= win", [ now ])
      end
    end
  end
end

# Altair — the in-memory webhook replay cache.
#
# A bounded set of already-accepted signature keys. Entries carry their own
# expiry; expired keys are ignored on lookup and pruned when the cache fills
# up, and the oldest live entry is evicted to keep memory bounded. One mutex
# guards every read and write, so a cache can be shared across fibers.
module Altair
  module Webhooks
    # Thread-safe, bounded store of webhook signature keys.
    class ReplayCache
      # The default maximum number of live entries retained.
      DEFAULT_MAX_ENTRIES = 10_000

      @entries = Hash(String, Time).new
      @order = [] of String
      @lock = Mutex.new

      # Opens a cache holding at most `max_entries` live keys.
      def initialize(max_entries : Int32 = DEFAULT_MAX_ENTRIES)
        raise ArgumentError.new("max_entries must be positive") if max_entries < 1

        @max_entries = max_entries
      end

      # Records `key` until `expires_at`, returning `false` if it was
      # already present and has not expired. Each key is consumed at most
      # once while it is live.
      def consume(key : String, expires_at : Time) : Bool
        @lock.synchronize do
          now = Time.utc
          if (expiry = @entries[key]?) && expiry > now
            return false
          elsif expiry
            @entries.delete(key)
            @order.delete(key)
          end

          prune(now) if @entries.size >= @max_entries
          if @entries.size >= @max_entries
            oldest = @order.shift?
            @entries.delete(oldest) if oldest
          end

          @entries[key] = expires_at
          @order << key
          true
        end
      end

      # Number of live entries currently retained.
      def size : Int32
        @lock.synchronize { @entries.size }
      end

      # Forgets all recorded keys.
      def clear : Nil
        @lock.synchronize do
          @entries.clear
          @order.clear
        end
      end

      # Drops expired entries and their queue positions. Called under the
      # mutex, only when the cache is at capacity.
      private def prune(now : Time) : Nil
        expired = [] of String
        @entries.each { |key, expiry| expired << key unless expiry > now }
        expired.each do |key|
          @entries.delete(key)
          @order.delete(key)
        end
      end
    end
  end
end

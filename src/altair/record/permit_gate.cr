# Altair — the batteries-included web framework for Crystal.
#
# This file defines `Altair::Record::PermitGate`, an admission control
# policy for the database stage. It caps how many fibers may hold a pooled
# connection at once: when a request path checks out a connection beyond
# the limit, the fiber parks on the gate's FIFO semaphore instead of piling
# onto the pool's condition-variable queue. Blocked fibers wait outside the
# pool, so under load the tail latency degrades gracefully instead of
# stacking on the pool's deep wait queue.
#
# The gate subscribes to `Altair::Record.on_checkout`; a zero limit arms
# nothing and the request path pays nothing. The migration runner and CLI
# never install the gate, so bulk work is never serialized by it.
module Altair
  module Record
    class PermitGate
      # The checkout hook id the gate registers and removes.
      HOOK_ID = :permit_gate
      @@enabled = false
      @@semaphore : Altair::Concurrency::Semaphore? = nil
      @@timeout = 5.seconds
      @@lock = Mutex.new

      # Whether the gate is currently armed.
      def self.enabled? : Bool
        @@enabled
      end

      # Arms the gate with `max_active` concurrent connections when the
      # value is positive, ensuring exactly one named checkout hook is
      # registered. A non-positive value disarms it and removes the hook.
      # Called whenever a request handler is built for an application.
      # `timeout` bounds how long a fiber waits on the FIFO gate; past the
      # deadline it raises `Altair::Concurrency::Timeout` instead of waiting
      # forever, and no permit is left stranded.
      def self.enable(max_active : Int32, timeout : Time::Span = 5.seconds) : Nil
        @@lock.synchronize do
          @@timeout = timeout
          @@semaphore = max_active > 0 ? Altair::Concurrency::Semaphore.new(max_active) : nil
          @@enabled = max_active > 0
        end
        if @@enabled
          register
        else
          unregister
        end
        nil
      end

      # Disarms the gate and removes its checkout hook when present, leaving
      # the armed state and the hook table consistent.
      def self.reset! : Nil
        @@lock.synchronize do
          @@enabled = false
          @@semaphore = nil
        end
        unregister
      end

      private def self.register : Nil
        Altair::Record.on_checkout(id: HOOK_ID) do |run|
          if semaphore = @@semaphore
            semaphore.with_permit(@@timeout) { run.call }
          else
            run.call
          end
        end
      end

      private def self.unregister : Nil
        return unless Altair::Record.hook_registered?(:checkout, id: HOOK_ID)
        Altair::Record.remove_hook(:checkout, id: HOOK_ID)
      end
    end
  end
end

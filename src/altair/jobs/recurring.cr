# Altair — the batteries-included web framework for Crystal.
#
# This file defines the declarative recurring-schedule configuration
# (`config.jobs.recurring`), the schedule entries it registers and the
# standard 5-field cron parser. Schedules are validated as they are
# registered at boot; `Altair::Jobs::Scheduler` turns their due occurrences
# into ordinary queue rows.
module Altair
  module Jobs
    # Background-job settings, exposed as `config.jobs`. The long-standing
    # `config.jobs_poll_interval`, `jobs_max_attempts` and `jobs_queues`
    # properties stay on `Altair::Config`; this bag owns recurring schedules
    # and their default time zone.
    class Config
      # The default time zone for recurring schedules, as a tz database name.
      getter time_zone : String = "UTC"

      # Registered recurring schedules in declaration order.
      getter schedules : Array(ScheduleEntry) = [] of ScheduleEntry

      # Declares recurring schedules. The yielded builder collects `add`
      # calls; validation happens immediately so misconfiguration fails at
      # boot. Entries are appended as a group only when the block returns
      # cleanly.
      #
      # ```
      # config.jobs.recurring do |schedule|
      #   schedule.add CleanupJob, every: 1.day, at: "03:00"
      #   schedule.add SyncJob, every: 15.minutes
      #   schedule.add WeeklyReportJob, cron: "0 9 * * 5"
      # end
      # ```
      def recurring(&block : ScheduleBuilder ->) : Nil
        builder = ScheduleBuilder.new(@time_zone)
        block.call(builder)
        @schedules.concat(builder.entries)
      end

      # Clears all registered schedules.
      def clear_schedules! : Nil
        @schedules.clear
      end

      # Sets and validates the default schedule time zone.
      def time_zone=(value : String) : Nil
        Time::Location.load(value)
        @time_zone = value
      rescue ex : Exception
        raise Altair::ConfigurationError.new("Unknown time zone #{value.inspect}: #{ex.message}")
      end
    end

    # Builder yielded by `config.jobs.recurring`, collecting schedule
    # declarations and validating job classes, times and cron expressions.
    class ScheduleBuilder
      # The entries added through this builder.
      getter entries : Array(ScheduleEntry) = [] of ScheduleEntry

      def initialize(@default_time_zone : String)
      end

      # Adds a recurring schedule for a job class constant.
      def add(job_class : Altair::Jobs::Job.class, *, every : Time::Span? = nil,
              at : String? = nil, cron : String? = nil, tz : String? = nil,
              name : String? = nil, payload : String = "{}") : ScheduleEntry
        add(job_class.name, every: every, at: at, cron: cron, tz: tz,
          name: name, payload: payload)
      end

      # Adds a recurring schedule for a job class name. Exactly one of
      # `every:` (with optional `at:` time-of-day anchor) or `cron:` must be
      # given; `tz:` defaults to the configured job time zone. The job class
      # must already be registered or registration raises immediately.
      def add(job_class : String, *, every : Time::Span? = nil,
              at : String? = nil, cron : String? = nil, tz : String? = nil,
              name : String? = nil, payload : String = "{}") : ScheduleEntry
        klass = Altair::Jobs::Job.registry[job_class]?
        unless klass
          raise Altair::ConfigurationError.new(
            "Unknown job class #{job_class.inspect} in recurring schedule"
          )
        end
        if every.nil? == cron.nil?
          raise Altair::ConfigurationError.new(
            "Schedule for #{job_class} must specify exactly one of every: or cron:"
          )
        end

        zone_name = tz || @default_time_zone
        location = begin
          Time::Location.load(zone_name)
        rescue ex : Exception
          raise Altair::ConfigurationError.new(
            "Unknown time zone #{zone_name.inspect} for schedule #{job_class}: #{ex.message}"
          )
        end

        interval = every
        if interval && interval <= Time::Span.zero
          raise Altair::ConfigurationError.new("Schedule #{job_class} every: must be positive")
        end

        at_seconds : Int32? = nil
        if at_value = at
          unless interval
            raise Altair::ConfigurationError.new("Schedule #{job_class} at: requires every:")
          end
          at_seconds = parse_at(at_value, job_class)
        end

        expression = cron ? CronExpression.new(cron, job_class) : nil
        schedule_name = name || job_class
        if schedule_name.empty?
          raise Altair::ConfigurationError.new("Schedule name must not be empty")
        end

        entry = ScheduleEntry.new(
          name: schedule_name,
          job_class: klass,
          job_class_name: job_class,
          queue_name: klass.queue_name,
          payload: payload,
          every: interval,
          at: at,
          at_seconds: at_seconds,
          cron: cron,
          cron_expression: expression,
          time_zone: zone_name,
          location: location
        )
        @entries << entry
        entry
      end

      private def parse_at(value : String, job_class : String) : Int32
        match = value.match(/\A(\d{1,2}):(\d{2})(?::(\d{2}))?\z/)
        unless match
          raise Altair::ConfigurationError.new(
            "Schedule #{job_class} has invalid at: #{value.inspect} (use HH:MM or HH:MM:SS)"
          )
        end
        hour = match[1].to_i
        minute = match[2].to_i
        second = match[3]?.try(&.to_i) || 0
        unless hour <= 23 && minute <= 59 && second <= 59
          raise Altair::ConfigurationError.new(
            "Schedule #{job_class} has invalid at: #{value.inspect} (use HH:MM or HH:MM:SS)"
          )
        end
        hour * 3600 + minute * 60 + second
      end
    end

    # One recurring schedule registered through `config.jobs.recurring`.
    class ScheduleEntry
      getter name : String
      getter job_class : Altair::Jobs::Job.class
      getter job_class_name : String
      getter queue_name : String
      getter payload : String
      getter every : Time::Span?
      getter at : String?
      getter cron : String?
      getter time_zone : String
      getter location : Time::Location

      def initialize(@name : String, @job_class : Altair::Jobs::Job.class,
                     @job_class_name : String, @queue_name : String,
                     @payload : String, @every : Time::Span?, @at : String?,
                     @at_seconds : Int32?, @cron : String?,
                     @cron_expression : CronExpression?, @time_zone : String,
                     @location : Time::Location)
      end

      # Returns the earliest occurrence at or after `time`, or strictly
      # after it when `inclusive` is false, normalized to UTC.
      def next_occurrence(time : Time, inclusive : Bool = false) : Time
        if expression = @cron_expression
          expression.next_occurrence(time, @location, inclusive)
        else
          next_interval_occurrence(time, @every.not_nil!, inclusive)
        end
      end

      private def next_interval_occurrence(time : Time, every : Time::Span,
                                           inclusive : Bool) : Time
        seconds = every.total_seconds
        whole_days = if seconds >= 86_400.0 && (seconds % 86_400.0) == 0.0
                       (seconds / 86_400.0).to_i32
                     end

        if days = whole_days
          at_seconds = @at_seconds || 0
          hour = at_seconds // 3600
          minute = (at_seconds % 3600) // 60
          second = at_seconds % 60
          local = time.in(@location)
          ref_day = day_number(local.year, local.month, local.day)
          today = Time.local(local.year, local.month, local.day, hour, minute, second,
            location: @location).to_utc
          satisfied = inclusive ? today >= time : today > time
          mod = ref_day % days
          if mod == 0 && satisfied
            return today
          end
          delta = mod == 0 ? days.to_i64 : days.to_i64 - mod
          target = Time.unix((ref_day + delta) * 86_400_i64)
          Time.local(target.year, target.month, target.day, hour, minute, second,
            location: @location).to_utc
        else
          anchor_ns = if at_seconds = @at_seconds
                        hour = at_seconds // 3600
                        minute = (at_seconds % 3600) // 60
                        second = at_seconds % 60
                        Time.local(1970, 1, 1, hour, minute, second,
                          location: @location).to_utc.to_unix_ns
                      else
                        0_i128
                      end
          step_ns = every.total_nanoseconds.to_i128
          ref_ns = time.to_unix_ns
          offset = ref_ns - anchor_ns
          if offset >= 0
            k = if inclusive
                  (offset + step_ns - 1) // step_ns
                else
                  offset // step_ns + 1
                end
            Time.unix_ns(anchor_ns + k * step_ns).to_utc
          else
            k = offset // step_ns
            candidate = anchor_ns + k * step_ns
            if inclusive ? candidate < ref_ns : candidate <= ref_ns
              candidate += step_ns
            end
            Time.unix_ns(candidate).to_utc
          end
        end
      end

      private def day_number(year : Int32, month : Int32, day : Int32) : Int64
        Time.utc(year, month, day).to_unix // 86_400
      end
    end

    # Parsed standard 5-field cron expression (`minute hour day-of-month
    # month day-of-week`), supporting `*`, lists, ranges and steps.
    class CronExpression
      MONTH_NAMES = {
        "JAN" => 1, "FEB" => 2, "MAR" => 3, "APR" => 4, "MAY" => 5, "JUN" => 6,
        "JUL" => 7, "AUG" => 8, "SEP" => 9, "OCT" => 10, "NOV" => 11, "DEC" => 12,
      }
      DOW_NAMES = {
        "SUN" => 0, "MON" => 1, "TUE" => 2, "WED" => 3, "THU" => 4,
        "FRI" => 5, "SAT" => 6,
      }

      getter source : String
      @minutes : Array(Bool)
      @hours : Array(Bool)
      @days : Array(Bool)
      @months : Array(Bool)
      @weekdays : Array(Bool)
      @dom_star : Bool
      @dow_star : Bool

      def initialize(expression : String, job_class : String)
        @source = expression
        fields = expression.strip.split(/\s+/)
        unless fields.size == 5
          raise Altair::ConfigurationError.new(
            "Invalid cron expression #{expression.inspect} for #{job_class}: expected 5 fields"
          )
        end
        @dom_star = fields[2].starts_with?("*")
        @dow_star = fields[4].starts_with?("*")
        @minutes = parse_field(fields[0], 0, 59, nil, expression, job_class)
        @hours = parse_field(fields[1], 0, 23, nil, expression, job_class)
        @days = parse_field(fields[2], 1, 31, nil, expression, job_class)
        @months = parse_field(fields[3], 1, 12, MONTH_NAMES, expression, job_class)
        @weekdays = parse_field(fields[4], 0, 7, DOW_NAMES, expression, job_class, weekday: true)
      end

      # Returns the earliest matching minute at or after `time`, or strictly
      # after it when `inclusive` is false, evaluated in `location` and
      # normalized to UTC.
      def next_occurrence(time : Time, location : Time::Location,
                          inclusive : Bool = false) : Time
        local = time.in(location)
        base = local.to_utc.to_unix
        exact_minute = local.second == 0 && local.nanosecond == 0
        candidate_unix = if inclusive && exact_minute
                           base
                         else
                           base - (base % 60) + 60
                         end
        candidate = Time.unix(candidate_unix).to_utc
        iterations = 0

        loop do
          iterations += 1
          if iterations > 100_000
            raise Altair::ConfigurationError.new(
              "Cron expression #{@source.inspect} has no upcoming occurrence"
            )
          end
          local = candidate.in(location)
          year = local.year
          month = local.month
          day = local.day
          unless @months[month]
            next_year, next_month = month == 12 ? {year + 1, 1} : {year, month + 1}
            candidate = Time.local(next_year, next_month, 1, 0, 0, 0,
              location: location).to_utc
            next
          end
          unless day_matches?(day, local.day_of_week.value % 7)
            ny, nm, nd = next_civil_date(year, month, day)
            candidate = Time.local(ny, nm, nd, 0, 0, 0, location: location).to_utc
            next
          end
          unless @hours[local.hour]
            if next_hour = next_allowed(@hours, local.hour)
              candidate = Time.local(year, month, day, next_hour, 0, 0,
                location: location).to_utc
            else
              ny, nm, nd = next_civil_date(year, month, day)
              candidate = Time.local(ny, nm, nd, 0, 0, 0, location: location).to_utc
            end
            next
          end
          unless @minutes[local.minute]
            if next_minute = next_allowed(@minutes, local.minute)
              candidate = Time.local(year, month, day, local.hour, next_minute, 0,
                location: location).to_utc
            elsif local.hour < 23
              candidate = Time.local(year, month, day, local.hour + 1, 0, 0,
                location: location).to_utc
            else
              ny, nm, nd = next_civil_date(year, month, day)
              candidate = Time.local(ny, nm, nd, 0, 0, 0, location: location).to_utc
            end
            next
          end
          return candidate
        end
      end

      private def parse_field(field : String, min : Int32, max : Int32,
                              names : Hash(String, Int32)?, expression : String,
                              job_class : String, weekday : Bool = false) : Array(Bool)
        bits = Array(Bool).new(weekday ? 7 : max + 1, false)
        invalid_cron(expression, job_class, "empty field") if field.empty?
        field.split(',').each do |part|
          invalid_cron(expression, job_class, "empty list item") if part.empty?
          base, step, ranged = split_step(part, expression, job_class)
          start_v, end_v = field_bounds(base, ranged, min, max, names,
            expression, job_class, weekday)
          if start_v < min || end_v > max || start_v > end_v
            invalid_cron(expression, job_class, "invalid range #{part.inspect}")
          end
          mark_field(bits, start_v, end_v, step, weekday)
        end
        invalid_cron(expression, job_class, "no values selected") unless bits.includes?(true)
        bits
      end

      private def split_step(part : String, expression : String,
                             job_class : String) : {String, Int32, Bool}
        slash = part.index('/')
        return {part, 1_i32, false} unless slash
        base = part[0, slash]
        step_text = part[(slash + 1)..]
        parsed_step = step_text.to_i?
        unless parsed_step && parsed_step > 0
          invalid_cron(expression, job_class, "invalid step #{step_text.inspect}")
        end
        {base, parsed_step, true}
      end

      private def field_bounds(base : String, ranged : Bool, min : Int32, max : Int32,
                               names : Hash(String, Int32)?, expression : String,
                               job_class : String, weekday : Bool) : {Int32, Int32}
        if base == "*"
          {min, weekday ? 6 : max}
        elsif dash = base.index('-')
          low = parse_value(base[0, dash], names, expression, job_class)
          high = parse_value(base[(dash + 1)..], names, expression, job_class)
          {low, high}
        else
          value = parse_value(base, names, expression, job_class)
          ranged ? {value, weekday ? 6 : max} : {value, value}
        end
      end

      private def mark_field(bits : Array(Bool), start_v : Int32, end_v : Int32,
                             step : Int32, weekday : Bool) : Nil
        value = start_v
        while value <= end_v
          mapped = weekday && value == 7 ? 0 : value
          bits[mapped] = true
          value += step
        end
      end

      private def parse_value(value : String, names : Hash(String, Int32)?,
                              expression : String, job_class : String) : Int32
        return invalid_cron(expression, job_class, "empty value") if value.empty?
        if names
          if mapped = names[value.upcase]?
            return mapped
          end
        end
        parsed = value.to_i?
        return parsed if parsed
        invalid_cron(expression, job_class, "invalid value #{value.inspect}")
      end

      private def invalid_cron(expression : String, job_class : String,
                               reason : String) : NoReturn
        raise Altair::ConfigurationError.new(
          "Invalid cron expression #{expression.inspect} for #{job_class}: #{reason}"
        )
      end

      private def day_matches?(day : Int32, weekday : Int32) : Bool
        if @dom_star && @dow_star
          true
        elsif @dom_star
          @weekdays[weekday]
        elsif @dow_star
          @days[day]
        else
          @days[day] || @weekdays[weekday]
        end
      end

      private def next_allowed(bits : Array(Bool), current : Int32) : Int32?
        index = current + 1
        while index < bits.size
          return index if bits[index]
          index += 1
        end
        nil
      end

      private def next_civil_date(year : Int32, month : Int32,
                                  day : Int32) : {Int32, Int32, Int32}
        days_in_month = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31}[month - 1]
        leap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
        max_day = month == 2 && leap ? 29 : days_in_month
        if day < max_day
          return {year, month, day + 1}
        elsif month == 12
          return {year + 1, 1, 1}
        else
          return {year, month + 1, 1}
        end
      end
    end
  end
end

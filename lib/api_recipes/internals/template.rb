# frozen_string_literal: true

module ApiRecipes
  module Internals
    # A string with {name} variables, used for the host, the base_url and the
    # values of the headers and of the query parameters sent with every request.
    # How a value is checked depends on the position.
    class Template
      VARIABLE = /\{([A-Za-z_]\w*)\}/
      # A variable whose value spans several segments: read in a base_url and
      # in the path of an endpoint only. Elsewhere it is text.
      SEGMENTS_VARIABLE = /\{\*([A-Za-z_]\w*)\}/
      # What a base_url reads: {name} and {*name}.
      PATH_VARIABLE = /\{(\*?)([A-Za-z_]\w*)\}/
      HOST_VALUE = /\A[A-Za-z0-9._-]+\z/
      CONTROL = /[\x00-\x1F\x7F]/
      POSITIONS = %i[host base_url header param].freeze
      SEGMENTS_RULE = 'must be one or more segments, none of them empty, "." or "..": ' \
                      'no slash at the start or at the end, and no two in a row'

      # value as one segment of a path: what base_url and the path of an
      # endpoint do with the value of a variable.
      def self.segment(value, name, api)
        text = value.to_s
        if value.nil? || text.empty? || text == '.' || text == '..'
          raise InvalidVariable.new(api, name, 'must not be blank, "." or ".."')
        end

        PathTemplate.escape(text)
      end

      # value as several segments of a path, for a {*name}: split on '/', each
      # piece encoded as one segment, the slashes kept. A piece that is empty,
      # "." or ".." raises, so the value never climbs or leaves the path.
      def self.segments(value, name, api)
        pieces = value.nil? ? [''] : value.to_s.split('/', -1)
        pieces = [''] if pieces.empty?
        raise InvalidVariable.new(api, name, SEGMENTS_RULE) if pieces.any? { |piece| ['', '.', '..'].include?(piece) }

        pieces.map { |piece| PathTemplate.escape(piece) }.join('/')
      end

      def initialize(string, position)
        raise ArgumentError, "unknown template position '#{position}'" unless POSITIONS.include?(position)

        @string = string.to_s.dup.freeze
        @position = position
        @names = (position == :base_url ? @string.scan(PATH_VARIABLE).map(&:last) : @string.scan(VARIABLE).flatten)
                 .map(&:to_sym).uniq.freeze
        freeze
      end

      attr_reader :names

      # Shows the variable names only: the string can hold a secret.
      def inspect
        "#<#{self.class} #{@position} variables: #{@names.empty? ? 'none' : @names.join(', ')}>"
      end

      def pretty_print(printer)
        printer.text(inspect)
      end

      def static?
        @names.empty?
      end

      def to_s
        @string
      end

      def expand(values, api:)
        return expand_path(values, api) if @position == :base_url

        @string.gsub(VARIABLE) do
          name = Regexp.last_match(1).to_sym
          raise MissingVariable.new(api, name) unless values.key?(name)

          encode(values[name], name, api)
        end
      end

      private

      def expand_path(values, api)
        @string.gsub(PATH_VARIABLE) do
          star = !Regexp.last_match(1).empty?
          name = Regexp.last_match(2).to_sym
          raise MissingVariable.new(api, name) unless values.key?(name)

          star ? self.class.segments(values[name], name, api) : self.class.segment(values[name], name, api)
        end
      end

      def encode(value, name, api)
        text = value.to_s
        bytes = text.b
        case @position
        when :host
          reject(api, name, 'must contain only letters, digits, dots, hyphens and underscores') unless HOST_VALUE.match?(bytes)
          text
        # http.rb encodes the name and the value of a query parameter.
        when :param then text
        else
          reject(api, name, 'must not contain control characters') if CONTROL.match?(bytes)
          text
        end
      end

      def reject(api, name, reason)
        raise InvalidVariable.new(api, name, reason)
      end
    end
  end
end

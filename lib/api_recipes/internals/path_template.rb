# frozen_string_literal: true

module ApiRecipes
  module Internals
    # The `path` of one endpoint, parsed once. Fixed text is percent-encoded at
    # parse time; the values of placeholders and of {variables} are encoded at
    # expand time.
    class PathTemplate
      NAME = /[A-Za-z_]\w*/
      FIXED_KEPT = /\A(?:[A-Za-z0-9\-._~!$&'()*+,;=:@\/]|%\h\h)/
      UNRESERVED = /[A-Za-z0-9\-._~]/
      ENCODED_SEQUENCE = /%25\h\h/
      VARIABLE_KINDS = %i[variable segments].freeze

      # Percent-encodes every byte outside letters, digits and -._~
      def self.escape(string)
        string.to_s.each_byte.map do |byte|
          char = byte.chr
          char.match?(UNRESERVED) ? char : format('%%%02X', byte)
        end.join
      end

      def self.parse(string)
        new(string.to_s).freeze
      end

      def initialize(string)
        @parts = parse_parts(string).freeze
        names = @parts.select { |kind, _| %i[param splat].include?(kind) }.map(&:last)
        repeated = names.find { |name| names.count(name) > 1 }
        raise ArgumentError, "placeholder '#{repeated}' is repeated in '#{string}'" if repeated
        @param_names = names.freeze
        @variable_names = @parts.select { |kind, _| VARIABLE_KINDS.include?(kind) }.map(&:last).uniq.freeze
        @segments = @parts.any? { |kind, _| kind == :segments }
      end

      # True when string, read as a path, has a {*name}. A string that is not
      # a valid path answers false: whoever compiles it reports why.
      def self.segments_variable?(string)
        parse(string.to_s).segments?
      rescue ArgumentError
        false
      end

      # param_names: the placeholders, which take an argument each, in order.
      # variable_names: the {variables} and {*variables} of the api, each once.
      attr_reader :param_names, :variable_names

      # Whether the path has a {*name}, whose value spans several segments.
      def segments?
        @segments
      end

      # The block, if given, is called with the name of a parameter, :slash when
      # its value (not a splat) contains '/' or :encoded when it contains a
      # sequence %XX, and the endpoint. It never receives the value.
      #
      # context gives the values of the variables (variables) and the name of
      # the api (definition.name). It is asked once, and only by a path that
      # has a variable.
      def expand(values, endpoint:, context: nil)
        remaining = values.dup
        out = +''
        index = 0
        variables = nil
        # No &block parameter and no block inside this loop: either would allocate
        # a Proc at every call. The values are read from their encoded form: a '/'
        # in the value is '%2F' there, and a sequence %XX is '%25' and two hex
        # digits (the only '%' in the output start an escape).
        while index < @parts.size
          kind, content = @parts[index]
          index += 1
          case kind
          when :text then out << content
          when :param
            encoded = encode_value(remaining.shift, content, endpoint)
            out << encoded
            if block_given?
              yield content, :slash, endpoint if encoded.include?('%2F')
              yield content, :encoded, endpoint if encoded.include?('%25') && encoded.match?(ENCODED_SEQUENCE)
            end
          when :splat
            encoded = encode_splat(remaining.shift, content, endpoint)
            out << encoded
            yield content, :encoded, endpoint if block_given? && encoded.include?('%25') && encoded.match?(ENCODED_SEQUENCE)
          when :variable, :segments
            raise ArgumentError, 'a path with variables needs a context' if context.nil?

            variables ||= context.variables
            api = context.definition.name
            raise MissingVariable.new(api, content) unless variables.key?(content)

            value = variables[content]
            out << (kind == :segments ? Template.segments(value, content, api) : Template.segment(value, content, api))
          end
        end
        out
      end

      def to_s
        @parts.map do |kind, content|
          case kind
          when :text then content
          when :param then ":#{content}"
          when :splat then "*#{content}"
          when :variable then "{#{content}}"
          when :segments then "{*#{content}}"
          end
        end.join
      end

      private

      def parse_parts(string)
        parts = []
        text = +''
        index = 0
        while index < string.length
          rest = string[index..]
          segment_start = index.zero? || string[index - 1] == '/'
          if rest.start_with?('\\:')
            text << ':'
            index += 2
          elsif rest.start_with?('\\{')
            text << '%7B'
            index += 2
          elsif (match = rest.match(/\A\{(\*?)(#{NAME})\}/o))
            flush(parts, text)
            parts << [match[1].empty? ? :variable : :segments, match[2].to_sym]
            index += match[0].length
          elsif (match = rest.match(/\A:(#{NAME})/o))
            flush(parts, text)
            parts << [:param, match[1].to_sym]
            index += match[0].length
          elsif segment_start && (match = rest.match(/\A\*(#{NAME})/o))
            flush(parts, text)
            parts << [:splat, match[1].to_sym]
            index += match[0].length
          elsif (match = rest.match(FIXED_KEPT))
            text << match[0]
            index += match[0].length
          else
            text << self.class.escape(rest[0])
            index += 1
          end
        end
        flush(parts, text)
        parts
      end

      def flush(parts, text)
        return if text.empty?
        parts << [:text, text.dup.freeze]
        text.clear
      end

      def encode_splat(value, name, endpoint)
        raise InvalidPathParameter.new(endpoint, name, 'is nil') if value.nil?
        pieces = value.to_s.b.split('/', -1)
        pieces = [''] if pieces.empty?
        pieces.map { |piece| encode_value(piece, name, endpoint) }.join('/')
      end

      def encode_value(value, name, endpoint)
        raise InvalidPathParameter.new(endpoint, name, 'is nil') if value.nil?
        string = value.to_s
        raise InvalidPathParameter.new(endpoint, name, 'is empty') if string.empty?
        raise InvalidPathParameter.new(endpoint, name, 'is a dot segment') if string == '.' || string == '..'
        self.class.escape(string)
      end
    end
  end
end

# frozen_string_literal: true

require 'forwardable'

module ApiRecipes
  # The result of a request: the http.rb response plus parsed data.
  class Response
    extend Forwardable

    KEY_PATTERN = /\A[a-z_][A-Za-z0-9_]*\z/
    BLANK = /\A[ \t\r\n]*\z/
    BLANK_BYTES = " \t\r\n".bytes.freeze
    PLAIN_TYPE = %r{\A[A-Za-z0-9._+/-]+\z}
    TYPE_LIMIT = 100
    TYPE_ADVICE = 'Set mime_type on the endpoint or on the api, or read response.body.to_s'
    JSON_TYPE = 'application/json'
    JSON_SUFFIX = '+json'

    attr_reader :original_response

    # Public instance methods of HTTP::Response (http.rb 6) except request and
    # deconstruct_keys, which would show the request, and uri, inspect, parse
    # and flush, which are defined here.
    def_delegators :@original_response,
                   :body, :charset, :chunked?, :code, :connection, :content_length, :content_type,
                   :cookies, :deconstruct, :headers, :mime_type, :proxy_headers,
                   :readpartial, :reason, :status, :to_a, :to_s, :to_str, :version

    # path: the path of the request, for the error of data. Never the address,
    # which can hold a credential in its query string.
    def initialize(http_response, mime_type: nil, success: nil, hidden_param: nil, path: nil)
      @original_response = http_response
      @path = path
      @mime_type = mime_type
      @success = success
      @hidden_param = hidden_param&.to_s
      @parsed = false
    end

    def data
      return @data if @parsed

      @data = read(@mime_type)
      @parsed = true
      @data
    end

    # Reads the body as data does, with the given type when there is one, and
    # keeps nothing. The parse of http.rb is not forwarded: its error quotes
    # the body.
    def parse(type = nil)
      case type
      when nil, '' then read(@mime_type)
      when String, Symbol then read(type)
      else raise ArgumentError, 'the type given to parse must be a String or a Symbol'
      end
    end

    # Reads the whole body, as the flush of http.rb does, and returns this
    # response: the one of http.rb holds the request.
    def flush
      @original_response.flush
      self
    end

    def success?
      return @success unless @success.nil?

      @original_response.status.success?
    end

    def uri
      uri = @original_response.uri
      return uri if @hidden_param.nil? || uri.query.nil?

      kept = uri.query.split('&').reject { |pair| hidden_pair?(pair) }
      uri.dup.tap { |copy| copy.query = kept.empty? ? nil : kept.join('&') }
    end

    def fill(object, only: nil, except: nil)
      only = only && Array(only).map(&:to_sym)
      except = except && Array(except).map(&:to_sym)
      data = self.data
      filled = case data
               when Hash
                 fill_object(object, data, only, except)
               when Array
                 data.map { |element| fill_object(object.new, element, only, except) }
               end
      yield filled, data, status if block_given?
      filled
    end

    # The type is text of the server, shown as in the error of data.
    def inspect
      type = @original_response.mime_type
      "#<#{[self.class.name, status, type && shown_type(type, quote: '')].compact.join(' ')}>"
    end

    # The http.rb response holds the request, with its credential: a Response
    # is never serialized.
    def marshal_dump = raise(TypeError, 'an ApiRecipes::Response cannot be serialized')

    def encode_with(_coder) = raise(TypeError, 'an ApiRecipes::Response cannot be serialized')

    def as_json(*) = raise(TypeError, 'an ApiRecipes::Response cannot be serialized: use response.data')

    def to_json(*) = raise(TypeError, 'an ApiRecipes::Response cannot be serialized: use response.data')

    private

    # nil for an empty body, whatever its type. given is the type to read it
    # with, nil for the one of the response. An error of http.rb about the
    # body is not raised as it is, and is not kept as the cause: its message
    # quotes the body.
    def read(given)
      return nil if blank?(body_text)

      type = given || @original_response.mime_type
      @original_response.parse(parser_type(type))
    rescue HTTP::ParseError => e
      raise unreadable(*parse_problem(e, type)), cause: nil
    end

    # JSON has one parser in http.rb, under one name: a JSON type that
    # http.rb has no parser for is read with that one. A parser that the
    # application registered for the type is left to read it.
    def parser_type(type)
      return type unless json?(type)

      HTTP::MimeType[type]
      type
    rescue HTTP::UnsupportedMimeTypeError
      JSON_TYPE
    end

    # application/json, or a type with the +json suffix
    # (application/problem+json), in any case: only text made of the
    # characters of a type, which the two values of a repeated header are not.
    def json?(type)
      return false unless type.is_a?(String) || type.is_a?(Symbol)

      name = type.to_s.b.downcase
      PLAIN_TYPE.match?(name) && (name == JSON_TYPE || name.end_with?(JSON_SUFFIX))
    end

    # An error of the network while the body arrives is let through. After
    # one, as after readpartial, http.rb no longer gives the body.
    def body_text
      @original_response.body.to_s
    rescue HTTP::StateError
      raise unreadable('the body is no longer available: it was read in parts, or reading it failed',
                       'Read data before readpartial'), cause: nil
    end

    # The first byte is looked at before the bytes are copied: a body that has
    # something to read is not copied.
    def blank?(text)
      text.empty? || (BLANK_BYTES.include?(text.getbyte(0)) && BLANK.match?(text.b))
    end

    # type is nil when the response has no type http.rb can read: then the
    # header is named, when it has something in it, without its parameters.
    def parse_problem(error, type)
      type ||= Array(@original_response.headers['Content-Type'])
               .map { |value| value.to_s.split(';', 2).first.to_s.strip }.reject(&:empty?).join(', ')
      return ["the body is not valid #{shown_type(type)}", 'Read response.body.to_s'] unless
        error.cause.is_a?(HTTP::UnsupportedMimeTypeError)
      return ['it has a body and no content type', TYPE_ADVICE] if type.to_s.empty?

      ["the content type #{shown_type(type)} has no parser", TYPE_ADVICE]
    end

    # The type is text of the server: only its first bytes are shown, as they
    # are when they are the characters of a type, escaped otherwise.
    def shown_type(type, quote: "'")
      bytes = type.to_s.b
      bytes = "#{bytes[0, TYPE_LIMIT]}..." if bytes.bytesize > TYPE_LIMIT
      PLAIN_TYPE.match?(bytes) ? "#{quote}#{bytes}#{quote}" : bytes.inspect
    end

    def unreadable(reason, advice)
      UnreadableResponse.new(@path, self, reason, advice)
    end

    def hidden_pair?(pair)
      name = pair.split('=', 2).first.to_s
      name == @hidden_param || URI.decode_www_form_component(name) == @hidden_param
    rescue ArgumentError
      false
    end

    def fill_object(object, attributes, only, except)
      return object unless attributes.is_a?(Hash)

      attributes.each do |key, value|
        key = key.to_s
        next unless KEY_PATTERN.match?(key)
        next if only && !only.include?(key.to_sym)
        next if except&.include?(key.to_sym)
        next unless object.respond_to?("#{key}=")

        object.public_send("#{key}=", value)
      end
      object
    end
  end
end

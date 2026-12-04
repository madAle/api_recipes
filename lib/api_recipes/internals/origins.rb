# frozen_string_literal: true

module ApiRecipes
  module Internals
    # The other origins a credential of the application may go to, as
    # credential_origins says in config.values: :any, or a list of whole
    # origins. The origin the credential was given for needs no entry.
    module Origins
      ANY = :any
      KEY = :credential_origins
      # A scheme, a host as the gem takes one and a port: nothing before,
      # nothing after, so no user, no path and no line break. It is matched
      # against ASCII text only: without its case, a letter of another
      # alphabet is taken for one of these.
      ENTRY = %r{\A(https?)://([A-Za-z0-9._-]+)(?::([0-9]{1,5}))?\z}i
      PORTS = (1..65_535)
      WHOLE = "'scheme://host' or 'scheme://host:port', with https or http as the scheme"

      class << self
        # nil, ANY, or a frozen list of origins written as a request writes
        # its own. An entry that is refused is named by its position, never
        # shown: it can hold a user and a password.
        def from(value, where)
          return nil if value.nil?
          return ANY if ANY.equal?(value)
          unless Array === value && !value.empty?
            raise ConfigurationError.new(["#{where}.#{KEY}: must be :any or a list of origins, each written as #{WHOLE}"])
          end

          value.each_with_index.map do |entry, index|
            written(entry) || raise(ConfigurationError.new(
              ["#{where}.#{KEY}: entry #{index + 1} is not an origin: write it as #{WHOLE}, and nothing else"]
            ))
          end.uniq.freeze
        end

        # Whether origins, as from returned them, name destination.
        def name?(origins, destination)
          return true if origins == ANY
          return false if origins.nil? || destination.nil?

          origins.any? { |origin| origin.casecmp?(destination) }
        end

        private

        # entry as Context#address writes an origin: without the default
        # port. nil when it is not a whole origin. What is checked is a copy
        # that is a String and nothing more: an object of a subclass is not
        # asked what it holds.
        def written(entry)
          return nil unless String === entry

          text = String.new(entry)
          return nil unless text.ascii_only?

          match = ENTRY.match(text)
          return nil unless match

          scheme = match[1].downcase
          port = match[3]&.to_i
          return nil unless port.nil? || PORTS.cover?(port)

          port = nil if port == Context::DEFAULT_PORTS[scheme]
          "#{scheme}://#{match[2]}#{":#{port}" if port}".freeze
        end
      end
    end
  end
end

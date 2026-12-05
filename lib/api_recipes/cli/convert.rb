# frozen_string_literal: true

require 'yaml'
require 'securerandom'

module ApiRecipes
  module CLI
    # The convert command: from a configuration file of a project to the text
    # of a portable recipe. The file is read and never run: an ERB tag becomes
    # a variable where a recipe can have one, and is left out elsewhere. What
    # is named like a credential is never copied. The result is checked as a
    # portable recipe before it is returned.
    class Convert
      # The file cannot become a recipe. reasons: one line each.
      class Refused < StandardError
        attr_reader :reasons

        def initialize(reasons)
          @reasons = Array(reasons)
          super(@reasons.join("\n"))
        end
      end

      # The arguments are wrong, or the file cannot be read.
      class Unusable < StandardError; end

      # variables: { name => environment variable or nil } for those without a
      # default; defaults: the same for those that have one. expressions:
      # { name => Ruby code } for every variable the conversion made: the code
      # of the tag it comes from, or the value that was written, as a literal.
      # verify_with: where one was left out, as [place, method name].
      # refs: { name => { place:, line:, credential:, literal: } }, where the
      # value of each of those variables is in the file.
      Result = Data.define(:name, :version, :text, :calls, :changes, :variables, :defaults, :expressions, :verify_with, :refs)

      Tag = Data.define(:line, :env, :default, :code)

      DEFAULT_VERSION = '1.0.0'
      COMMENT = /<%#.*?%>/m
      OUTPUT = /<%=(.*?)-?%>/m
      # A tag longer than this is not read as a read of the environment.
      MAX_TAG = 300
      # More values than a recipe can hold: aliases can make them from a few lines.
      MAX_VALUES = 200_000
      ENV_FETCH = /\AENV\.fetch\(\s*(?:'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)")\s*(?:,\s*([^,()]+?)\s*)?\)\z/
      ENV_INDEX = /\AENV\[\s*(?:'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)")\s*\](?:\s*\|\|\s*([^|&]+?))?\z/
      # A header or a parameter with such a name holds a credential.
      CREDENTIAL = /auth|key|token|secret|passw|credential|signature|cookie|session/i
      SENT = %w[default_headers default_params].freeze
      # The options of a request that a variable can give whole.
      OPTION_KEYS = Internals::OptionValue::KEYS.map(&:to_s).freeze
      API_ORDER = %w[recipe auth variables protocol host port base_url timeout on_bad_code mime_type
                     default_headers default_params].freeze
      ENDPOINT_ORDER = %w[path verb route ok_code resource timeout on_bad_code mime_type default_headers default_params].freeze

      # calls: write beside each endpoint how it is called in Ruby.
      def initialize(file, name: nil, version: DEFAULT_VERSION, calls: false)
        @file = file
        @wanted = name
        @version = version
        @calls = calls
        # The mark of a tag: random, so that no file can write one.
        @mark = "__API_RECIPES_ERB_#{SecureRandom.hex(8)}_"
        @token = /#{@mark}(\d+)__/
      end

      def call
        raise Unusable, '--version: must be made of digits, letters and dots, such as 1.2.0' unless version_valid?
        raise Unusable, "#{shown(@file)}: is already called #{Internals::Recipe::SUFFIX}: check it with `api_recipes check`" if @file.end_with?(Internals::Recipe::SUFFIX)

        @changes = []
        @variables = {}
        @origins = {}
        @envs = {}
        @expressions = {}
        @verify_with = []
        @secret = []
        @given = {}
        @refs = {}
        @segments = false
        name, options = api(parsed(plain(source)))
        @name = name
        declared = options['variables']
        refuse('variables: must be a mapping of names') unless declared.nil? || declared.is_a?(Hash)
        (declared || {}).each_key { |variable| @origins[variable.to_s] = :declared }
        refuse('the name of the api must be made of lowercase letters, digits, - and _ to be the name of a recipe') unless Internals::Recipe::NAME.match?(name)
        refuse('already has the key recipe: rename the file to NAME.recipe.yml and check it') if options.key?('recipe')

        body = api_options(options)
        body = { 'recipe' => { 'name' => name, 'version' => @version, 'format' => @segments ? Internals::Recipe::SEGMENTS_FORMAT : Internals::Recipe::FORMATS.first } }.merge(body)
        # A variable that has no default needs no declaration: the recipe
        # uses it, and that makes it a variable that a value must be given to.
        written = @variables.reject { |_, spec| spec.empty? }
        body['variables'] = (body['variables'] || {}).merge(written) unless written.empty?
        options = ordered(body, API_ORDER)
        text = Text.new(name, options).to_yaml
        definition = checked(name, text)
        # The calls are those of the recipe just checked. The text is read
        # back when it is written: the comments leave the data as it is.
        text = Text.new(name, options, Calls.of(definition)).to_yaml if @calls
        Result.new(name: name, version: @version, text: text, calls: definition.routes.size, changes: @changes,
                   variables: env_of(false).merge(@given), defaults: env_of(true).slice(*@expressions.keys), expressions: @expressions,
                   verify_with: @verify_with,
                   refs: @refs.to_h { |variable, ref| [variable, ref.merge(credential: ref[:credential] || @secret.include?(variable))] })
      end

      # What is said after the recipe is written in path: what changed from
      # the file, and what the application gives from now on. It holds names
      # only, never a value of the file.
      def self.report(result, source, path, out)
        calls = result.calls
        out.puts "#{result.name} #{result.version} is written in #{path}: #{calls} call#{'s' unless calls == 1}"
        unless result.changes.empty?
          out.puts '', "What changed from #{Recipes::Summary.shown(source, 100)}"
          result.changes.each { |change| out.puts "  #{change}" }
        end
        out.puts '', 'In the file that calls ApiRecipes.configure, inside its block:'
        Code.show(out, Snippet.new(result, source).lines)
        unless result.defaults.empty?
          out.puts "Variables that have a default in the recipe: #{result.defaults.keys.join(', ')}. .compact leaves out " \
                   'the ones whose code gives nil.', ''
        end
        out.puts "Read the file, then check it: api_recipes check #{path}"
      end

      # The apis that text describes, with every ERB tag read as the same
      # word: what two texts must share to describe the same thing.
      def self.shape(text)
        plain = text.gsub(COMMENT, '').gsub(OUTPUT, '__API_RECIPES_ERB__')
        raise Refused.new(['an ERB tag decides the structure of the file']) if plain.gsub('<%%', '').include?('<%')

        data = YAML.safe_load(plain, permitted_classes: [Symbol], aliases: true)
        data.is_a?(Hash) ? data.transform_keys(&:to_s) : {}
      end

      private

      def shown(text) = Recipes::Summary.shown(text, 100)

      def refuse(reasons) = raise(Refused.new(Array(reasons).map { |reason| "#{shown(@file)}: #{reason}" }))

      def version_valid?
        @version.is_a?(String) && @version.length <= Internals::Recipe::MAX_VERSION && Internals::Recipe::VERSION.match?(@version)
      end

      def source
        raise Unusable, "#{shown(@file)}: no such file" unless File.exist?(@file)
        raise Unusable, "#{shown(@file)}: is not a file that can be read" unless File.file?(@file) && File.readable?(@file)
        raise Unusable, "#{shown(@file)}: is larger than a recipe can be" if File.size(@file) > Internals::Recipe::MAX_BYTES

        text = File.binread(@file).force_encoding(Encoding::UTF_8)
        refuse('is not text') if text.include?("\0") || !text.valid_encoding?
        text
      rescue SystemCallError => e
        raise Unusable, "#{shown(@file)}: cannot be read (#{e.class.name.split('::').last})"
      end

      # The text with each output tag replaced by a token, and the tags kept
      # aside. Nothing of a tag is run.
      def plain(text)
        @tags = []
        plain = text.gsub(COMMENT) { |comment| comment.gsub(/[^\n]/, '') }
        plain = plain.gsub(OUTPUT) do
          code = Regexp.last_match(1)
          @tags << tag(code, Regexp.last_match.pre_match.count("\n") + 1)
          "#{@mark}#{@tags.size - 1}__#{"\n" * code.count("\n")}"
        end
        left = plain.gsub('<%%', '')
        return plain.gsub('<%%', '<%') unless left.include?('<%')

        lines = left.each_line.with_index(1).select { |line, _| line.include?('<%') }.map(&:last)
        raise Refused.new(lines.map do |line|
          "#{shown(@file)}:#{line}: an ERB tag that is not <%= ... %> decides the structure of the file: " \
            'write the file without it first'
        end)
      end

      # What can be known of a tag without running it: the environment
      # variable it reads and the default written beside it.
      def tag(code, line)
        code = code.strip
        match = code.length <= MAX_TAG && (ENV_FETCH.match(code) || ENV_INDEX.match(code))
        return Tag.new(line: line, env: nil, default: nil, code: code) unless match

        Tag.new(line: line, env: match[1] || match[2], default: literal(match[3]), code: code)
      end

      def literal(code)
        case code
        when /\A'([^'\\]*)'\z/, /\A"([^"\\#]*)"\z/ then Regexp.last_match(1)
        when /\A\d+\z/ then code.to_i
        when /\A\d+\.\d+\z/ then code.to_f
        when 'true' then true
        when 'false' then false
        end
      end

      def parsed(text)
        data = YAML.safe_load(text, permitted_classes: [Symbol], aliases: true)
        refuse('does not describe an api') unless data.is_a?(Hash) && !data.empty?
        bounded(data)
        named = names_from_tags(data)
        unless named.empty?
          raise Refused.new(named.map { |line| "#{shown(@file)}:#{line}: an ERB tag gives a name: a recipe needs the name written" })
        end

        stringify(data)
      rescue Psych::SyntaxError => e
        refuse("is not valid YAML, at line #{e.line}")
      rescue Psych::Exception
        refuse('is not valid YAML')
      end

      # Aliases make a huge structure from a few lines: it is counted before
      # anything walks it whole.
      def bounded(value, seen = [0])
        seen[0] += 1
        refuse('describes more values than a recipe can hold') if seen[0] > MAX_VALUES
        case value
        when Hash then value.each { |key, inner| bounded(key, seen) && bounded(inner, seen) }
        when Array then value.each { |inner| bounded(inner, seen) }
        end
        true
      end

      # The lines of the tags that stand where a name does.
      def names_from_tags(value, found = [])
        case value
        when Hash
          value.each do |key, inner|
            key.to_s.scan(@token) { found << @tags[Regexp.last_match(1).to_i].line }
            names_from_tags(inner, found)
          end
        when Array then value.each { |inner| names_from_tags(inner, found) }
        end
        found
      end

      def stringify(value)
        case value
        when Hash then value.to_h { |key, inner| [key.to_s, stringify(inner)] }
        when Array then value.map { |inner| stringify(inner) }
        when Symbol then value.to_s
        else value
        end
      end

      def api(data)
        names = data.keys
        if @wanted
          raise Unusable, "#{shown(@file)}: does not describe an api called #{shown(@wanted)}" unless data.key?(@wanted)

          refuse('does not describe an api') unless data[@wanted].nil? || data[@wanted].is_a?(Hash)
          return [@wanted, data[@wanted] || {}]
        end
        unless names.size == 1
          raise Unusable, "#{shown(@file)}: describes #{names.size} apis (#{names.map { |name| shown(name) }.join(', ')}): choose one with --name"
        end

        refuse('does not describe an api') unless data[names.first].is_a?(Hash)
        [names.first, data[names.first]]
      end

      def api_options(options)
        out = {}
        options.each do |key, value|
          case key
          when 'verify_with' then left_out(key, value)
          when 'variables' then out[key] = declared_variables(value)
          when 'host' then out[key] = with_variables(value, key, key)
          when 'base_url' then out[key] = with_variables(as_text(value, key), key, key, star: true)
          when *OPTION_KEYS then out[key] = option(value, key, key)
          when *SENT then out[key] = sent(value, key)
          when 'endpoints' then out[key] = endpoints(value, key)
          else keep(out, key, value, key)
          end
        end
        out
      end

      # The variables the file declares already. A default that a tag gives
      # is given by the application from now on.
      def declared_variables(value)
        value.to_h do |name, spec|
          next [name, spec] unless spec.is_a?(Hash) && holds_tag?(spec['default'])

          match = /\A#{@token.source}\z/.match(spec['default'].to_s)
          refuse("variables.#{shown(name)}.default: an ERB tag gives a part of the value: a recipe needs it written") unless match
          @expressions[name.to_s] = @tags[match[1].to_i].code
          @given[name.to_s] = @tags[match[1].to_i].env
          @refs[name.to_s] = { place: "variables.#{name}.default", line: @tags[match[1].to_i].line, credential: false }
          @changes << "variables.#{shown(name)}.default: came from an ERB tag: the application gives the variable from now on"
          [name, spec.reject { |key, _| key == 'default' }]
        end
      end

      def endpoints(value, where)
        return value unless value.is_a?(Hash)

        value.to_h do |name, options|
          here = "#{where}.#{name}"
          [name, options.is_a?(Hash) ? ordered(endpoint(options, here, name), ENDPOINT_ORDER) : fixed(options, here)]
        end
      end

      def endpoint(options, where, name)
        out = {}
        options.each do |key, value|
          here = "#{where}.#{key}"
          case key
          when 'verify_with' then left_out(here, value)
          when 'path' then out[key] = with_variables(as_text(value, here), here, "#{name}_path", star: true)
          when *OPTION_KEYS then out[key] = option(value, here, "#{name}_#{key}")
          when *SENT then out[key] = sent(value, here)
          when 'endpoints' then out[key] = endpoints(value, here)
          else keep(out, key, value, here)
          end
        end
        out
      end

      def left_out(where, value)
        @verify_with << [where, holds_tag?(value) ? nil : value.to_s]
        @changes << "#{shown(where)}: left out, a recipe cannot carry it: give it where a class declares the api, " \
                    "as `api :#{@name}, verify_with: ...`"
      end

      # Headers and parameters: a tag becomes a variable, and what is named
      # like a credential is never copied.
      def sent(value, where)
        return fixed(value, where) unless value.is_a?(Hash)

        value.to_h do |name, content|
          here = "#{where}.#{name}"
          if content.to_s.length > Internals::Recipe::MAX_LENGTH
            refuse("#{shown(here)}: is longer than the #{Internals::Recipe::MAX_LENGTH} characters a recipe allows for a value")
          end
          secret = CREDENTIAL.match?(name) && !given_by_variables?(content)
          if !secret && content.is_a?(String) && Code::UNSAFE.match?(content.gsub(@token, ''))
            refuse("#{shown(here)}: holds a character that is not printed: a recipe holds visible text only")
          end
          if secret
            [name, credential(content, here, name)]
          elsif text_in_braces?(content, escaped: false)
            [name, braces_kept(content, here, name)]
          else
            [name, with_variables(content, here, name)]
          end
        end
      end

      # A word in braces that the file does not declare as a variable: 2.x
      # sent it as text, and 3.0 would read it as a variable. In a path and
      # in the base_url a backslash before the brace already keeps it text;
      # a header and a parameter have no such escape. With a star, {*word},
      # it was text in every version before, declared or not: in a path and
      # in the base_url 3.0 reads it as a variable of several segments.
      TEXT_IN_BRACES = /(?<!\\)\{(\*?)([A-Za-z_]\w*)\}/

      def text_in_braces?(value, escaped: true)
        return false unless value.is_a?(String)
        return value.scan(Internals::Template::VARIABLE).flatten.any? { |name| @origins[name] != :declared } unless escaped

        value.scan(TEXT_IN_BRACES).any? { |star, name| !star.empty? || @origins[name] != :declared }
      end

      # In a path and in the base_url a brace is kept as text with a backslash.
      def as_text(value, where)
        return value unless text_in_braces?(value)

        value.gsub(TEXT_IN_BRACES) do
          star, name = Regexp.last_match.captures
          next Regexp.last_match(0) if star.empty? && @origins[name] == :declared

          word = "{#{star}#{shown(name)}}"
          @changes << "#{shown(where)}: #{word} was text in 2.x and would be a variable: it is written \\#{word}"
          "\\{#{star}#{name}}"
        end
      end

      # A header or a parameter has no way to write a brace as text: the value
      # becomes the default of a variable, which is sent as it is.
      def braces_kept(content, where, name)
        if @token.match?(content)
          refuse("#{shown(where)}: holds a word in braces, which was text in 2.x, and an ERB tag: a recipe cannot keep both " \
                 'as they were; write the value by hand')
        end
        # Its own kind of code: a credential with the same text never shares
        # this variable, nor its default.
        variable = declare(variable_name(name), [:text, content], nil, content)
        @changes << "#{shown(where)}: a word in braces was text in 2.x and would be a variable: the value is the default of " \
                    "the variable {#{variable}}"
        "{#{variable}}"
      end

      # A value that is already made of variables only, or of text and
      # variables the file declares, holds nothing to hide.
      def given_by_variables?(content)
        return false unless content.is_a?(String) && !@token.match?(content)

        names = content.scan(Internals::Template::VARIABLE).flatten
        !names.empty? && names.all? { |name| @origins[name] == :declared }
      end

      def credential(content, where, name)
        tags = content.to_s.scan(@token).flatten.map { |index| @tags[index.to_i] }
        if tags.size == 1 && content.to_s.match?(/\A#{@token.source}\z/)
          variable = variable_for(tags.first, name, where, default: false)
          @changes << "#{shown(where)}: the ERB tag is now the variable {#{variable}}; the value is not in the recipe"
        else
          code = written(content)
          variable = declare(variable_name(name), code, nil, nil)
          @expressions[variable] ||= code
          @refs[variable] ||= { place: where, line: nil, credential: true, literal: true }
          @changes << "#{shown(where)}: looks like a credential: its value is not copied, it is now the variable {#{variable}}"
        end
        "{#{variable}}"
      end

      # A value where a recipe can have a variable.
      # star: in the base_url and in a path, where 2.x put the value of the
      # tag as it was, slashes included: the variable spans several segments,
      # and the recipe asks for the format that knows {*name}.
      def with_variables(value, where, fallback, star: false)
        return fixed(value, where) unless value.is_a?(String) && @token.match?(value)

        value.gsub(@token) do
          tag = @tags[Regexp.last_match(1).to_i]
          variable = variable_for(tag, fallback, where, default: true)
          kept = @variables[variable].key?('default') ? ', with the default written in the tag' : ''
          @segments ||= star
          as_variable = "{#{'*' if star}#{variable}}"
          @changes << "#{shown(where)}: the ERB tag is now the variable #{as_variable}#{kept}"
          refused_default(where, variable) if star
          as_variable
        end
      end

      # 2.x joined the slashes of a value; a {*name} refuses a value that
      # starts or ends with one, has two in a row or is empty. Said with the
      # place and the name, never with the value.
      def refused_default(where, variable)
        spec = @variables[variable]
        return unless spec.key?('default')

        Internals::Template.segments(spec['default'], variable, @name)
      rescue InvalidVariable
        @changes << "#{shown(where)}: the default written in the tag is not a value that {*#{variable}} takes: one or more " \
                    'segments, with no slash at the start or at the end and no two in a row. Correct it in the recipe ' \
                    'and in the code of the tag, which config.values gives'
      end

      def variable_for(tag, fallback, where, default:)
        # What is named like a credential in the environment has no default either.
        default &&= !CREDENTIAL.match?(tag.env.to_s)
        name = declare(variable_name(tag.env || fallback), tag.code, tag.env, default ? tag.default : nil)
        @refs[name] ||= { place: where, line: tag.line, credential: !default }
        # A variable that gives a credential has no default, also when the
        # same environment variable is read elsewhere with one.
        @secret << name unless default
        @variables[name] = {} if @secret.include?(name)
        @expressions[name] ||= tag.code
        name
      end

      # A value written in the file, as the Ruby code that gives it again. A
      # tag inside it stays what it was: an interpolation.
      def written(content)
        return content.to_s.inspect unless content.is_a?(String) && @token.match?(content)

        parts = content.split(@token).each_slice(2).flat_map do |text, index|
          [text.inspect[1..-2], index && "\#{#{@tags[index.to_i].code}}"]
        end
        "\"#{parts.compact.join}\""
      end

      # One of the options of a request: a tag that gives it whole becomes a
      # variable, which is all a recipe can have there.
      def option(value, where, fallback)
        return value unless holds_tag?(value)
        return with_variables(value, where, fallback) if value.is_a?(String) && value.match?(/\A#{@token.source}\z/)

        refuse("#{shown(where)}: an ERB tag gives a part of the value: a recipe needs it written, or given whole by one tag")
      end

      def variable_name(text)
        name = text.to_s.downcase.gsub(/[^a-z0-9_]+/, '_').gsub(/\A_+|_+\z/, '')
        name = "v_#{name}" unless name.match?(/\A[a-z_]/)
        name
      end

      # Declares the variable and returns its name. The same code gives the
      # same variable; another code gives another one, also at the same place
      # or for the same environment variable, so that nothing is lost.
      def declare(name, code, env, default)
        taken = @origins.key(code)
        return taken if taken

        base = name
        number = 1
        name = "#{base}_#{number += 1}" while @origins.key?(name)
        @origins[name] = code
        @variables[name] = default.nil? ? {} : { 'default' => default.to_s }
        @envs[name] = env
        name
      end

      def env_of(with_default)
        @variables.select { |_, spec| spec.key?('default') == with_default }.keys.sort.to_h { |name| [name, @envs[name]] }
      end

      # Any other option: a recipe cannot have a variable there.
      def keep(out, key, value, where)
        unless holds_tag?(value)
          out[key] = value
          return
        end

        tag = value.is_a?(String) && (match = /\A#{@token.source}\z/.match(value)) ? @tags[match[1].to_i] : nil
        if tag && !tag.default.nil?
          out[key] = tag.default
          @changes << "#{shown(where)}: came from an ERB tag: the recipe has the default written in the tag"
        else
          @changes << "#{shown(where)}: came from an ERB tag with no default that can be read without running it: " \
                      'left out, so the default of the gem applies; write the value in the recipe if it is always the same'
        end
      end

      def fixed(value, where)
        return value unless holds_tag?(value)

        refuse("#{shown(where)}: an ERB tag gives a value that a recipe needs written")
      end

      def holds_tag?(value)
        case value
        when Hash then value.any? { |key, inner| @token.match?(key.to_s) || holds_tag?(inner) }
        when Array then value.any? { |inner| holds_tag?(inner) }
        when String then @token.match?(value)
        else false
        end
      end

      def ordered(options, order)
        first = order.select { |key| options.key?(key) }
        (first + (options.keys - first - ['endpoints']) + (options.key?('endpoints') ? ['endpoints'] : [])).to_h { |key| [key, options[key]] }
      end

      # The result must be a portable recipe. Returns its compiled tree.
      def checked(name, text)
        file_name = "#{name}#{Internals::Recipe::SUFFIX}"
        Internals::Recipe.parse(text, file_name, file_name: file_name).definition
      rescue ConfigurationError => e
        problems = e.errors.map { |problem| problem.delete_prefix("#{file_name}: ") }
        raise Refused.new(["#{shown(@file)} cannot become a portable recipe:"] + problems.map { |problem| "  #{problem}" })
      end

      # The text of the recipe. Every name and every value is written by Ruby's
      # YAML generator, on one line, and the text is read back and compared
      # with the data before it is returned.
      class Text
        INTERNAL = 'internal error: the recipe does not read back as it was written, so nothing was written'

        COMMENT_COLUMN = 34

        # calls: { names of an endpoint => how it is called }, written in a
        # comment beside the endpoint.
        def initialize(name, options, calls = {})
          @name = name
          @options = options
          @calls = calls
        end

        def to_yaml
          @lines = []
          line(0, "#{scalar(@name)}:")
          options(1, @options, [])
          text = "#{@lines.join("\n")}\n"
          raise Refused.new([INTERNAL]) unless YAML.safe_load(text) == { @name => @options }

          text
        rescue Psych::Exception
          raise Refused.new([INTERNAL])
        end

        private

        # The options of the api, or of the endpoint that names holds from the
        # api down. Only the entries of its `endpoints` are endpoints: a
        # header or a parameter with the name of one gets no call.
        def options(indent, body, names)
          body.each do |key, value|
            next write(indent, key, value) unless key.to_s == 'endpoints' && value.is_a?(Hash) && !value.empty?

            line(indent, "#{scalar(key)}:")
            value.each { |name, inner| endpoint(indent + 1, name, inner, names + [name.to_s]) }
          end
        end

        def endpoint(indent, name, body, names)
          return write(indent, name, body, @calls[names]) unless body.is_a?(Hash) && !body.empty?

          line(indent, "#{scalar(name)}:", @calls[names])
          options(indent + 1, body, names)
        end

        def write(indent, key, value, comment = nil)
          written = scalar(key)
          case value
          when Hash
            if value.empty?
              line(indent, "#{written}: {}", comment)
            else
              line(indent, "#{written}:", comment)
              value.each { |name, inner| write(indent + 1, name, inner) }
            end
          when Array then line(indent, "#{written}: [#{value.map { |item| scalar(item) }.join(', ')}]", comment)
          when nil then line(indent, "#{written}:", comment)
          else line(indent, "#{written}: #{scalar(value)}", comment)
          end
        end

        def line(indent, text, comment = nil)
          text = "#{'  ' * indent}#{text}"
          @lines << (comment ? "#{text.ljust(COMMENT_COLUMN - 1)} # #{comment}" : text)
        end

        def scalar(content)
          plain = content.is_a?(String) || content.is_a?(Integer) || content.is_a?(Float) || content == true || content == false
          raise Refused.new(['a value of the file is not text, a number, true or false: a recipe holds nothing else']) unless plain

          written = YAML.dump([content], line_width: -1)[/\A---\n- (.*)\n\z/m, 1]
          raise Refused.new(['a name or a value of the file takes more than one line: a recipe holds one line each']) if written.nil? || written.include?("\n")

          written
        end
      end
    end
  end
end

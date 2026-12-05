require 'spec_helper'

describe ApiRecipes::Response do
  let(:url) { "#{base_url}/things" }

  def configure(endpoint = {}, api = {})
    configure_test_apis(svc: { host: 'api.example.test' }.merge(api).merge(endpoints: { things: endpoint }))
    ApiRecipes.svc
  end

  def respond_with(body, content_type, status = 200)
    stub_request(:get, url).to_return(status: status, body: body, headers: { 'Content-Type' => content_type })
  end

  it 'is what run returns' do
    respond_with('{}', 'application/json')
    expect(configure.things.run).to be_a(described_class)
  end

  it 'parses a JSON object' do
    respond_with('{"login":"octocat","id":1}', 'application/json')
    expect(configure.things.run.data).to eq('login' => 'octocat', 'id' => 1)
  end

  it 'parses a JSON array' do
    respond_with('[{"id":1},{"id":2}]', 'application/json; charset=utf-8')
    expect(configure.things.run.data).to eq([{ 'id' => 1 }, { 'id' => 2 }])
  end

  it 'parses the body only once' do
    respond_with('{"id":1}', 'application/json')
    response = configure.things.run
    expect(response.original_response).to receive(:parse).once.and_call_original
    2.times { response.data }
  end

  it 'gives access to status, headers and body of the http.rb response' do
    respond_with('{"id":1}', 'application/json', 201)
    response = configure(ok_code: 201).things.run

    expect(response.code).to eq(201)
    expect(response.status.success?).to eq(true)
    expect(response.headers['Content-Type']).to eq('application/json')
    expect(response.body.to_s).to eq('{"id":1}')
    expect(response.original_response).to be_a(HTTP::Response)
  end

  describe 'with a content type that is not JSON' do
    before { respond_with('{"id":1}', 'text/plain') }

    it 'cannot read data, but the body is available' do
      response = configure.things.run
      expect { response.data }.to raise_error(ApiRecipes::UnreadableResponse)
      expect(response.body.to_s).to eq('{"id":1}')
    end

    it 'parses data with the mime_type of the endpoint' do
      expect(configure(mime_type: 'application/json').things.run.data).to eq('id' => 1)
    end

    it 'parses data with the mime_type of the api' do
      expect(configure({}, mime_type: 'application/json').things.run.data).to eq('id' => 1)
    end

    it 'parses data with a mime_type given as a Symbol, an alias of http.rb' do
      expect(configure(mime_type: :json).things.run.data).to eq('id' => 1)
      expect(configure({}, mime_type: :json).things.run.data).to eq('id' => 1)
    end

    it 'parses data with a Symbol mime_type given to with' do
      expect(configure.with(mime_type: :json).things.run.data).to eq('id' => 1)
      expect(configure.things.with(mime_type: :json).run.data).to eq('id' => 1)
    end
  end

  describe '#data' do
    let(:advice) { 'Set mime_type on the endpoint or on the api, or read response.body.to_s' }

    def unreadable(response)
      response.data
      nil
    rescue ApiRecipes::UnreadableResponse => e
      e
    end

    it 'gives nil for an empty body' do
      stub_request(:get, url).to_return(status: 204, body: '')
      response = configure.things.run
      expect(response.data).to be_nil
      expect(response.body.to_s).to eq('')
    end

    it 'gives nil for an empty body that names a type' do
      respond_with('', 'application/json')
      expect(configure.things.run.data).to be_nil
    end

    it 'gives nil for an empty body when mime_type gives the type' do
      stub_request(:get, url).to_return(status: 200, body: '')
      expect(configure(mime_type: 'application/json').things.run.data).to be_nil
    end

    it 'gives nil for a body of spaces and line breaks' do
      respond_with(" \r\n\t", 'application/json')
      expect(configure.things.run.data).to be_nil
    end

    it 'gives nil for a HEAD request that names a type' do
      stub_request(:head, url).to_return(status: 200, body: '', headers: { 'Content-Type' => 'application/json' })
      expect(configure(verb: :head).things.run.data).to be_nil
    end

    it 'does not ask http.rb to parse an empty body, and reads it once' do
      respond_with('', 'application/json')
      response = configure.things.run
      expect(response.original_response).not_to receive(:parse)
      expect(response.original_response.body).to receive(:to_s).once.and_call_original
      2.times { expect(response.data).to be_nil }
    end

    it 'raises UnreadableResponse for a body with no content type' do
      stub_request(:get, url).to_return(status: 200, body: '{"id":1}')
      response = configure.things.run
      error = unreadable(response)
      expect(error.message).to eq("cannot read the data of the response on route '/things' (200): " \
                                  "it has a body and no content type. #{advice}")
      expect(error.path).to eq('/things')
      expect(error.response).to equal(response)
      expect(error.cause).to be_nil
      expect(error).to be_a(ApiRecipes::Error)
      expect(error).not_to be_a(HTTP::Error)
    end

    it 'raises UnreadableResponse for a type that has no parser' do
      respond_with('hello', 'text/plain; charset=utf-8')
      response = configure.things.run
      expect(unreadable(response).message).to eq("cannot read the data of the response on route '/things' (200): " \
                                                 "the content type 'text/plain' has no parser. #{advice}")
      expect(response.body.to_s).to eq('hello')
    end

    it 'names the type that mime_type gave when it has no parser' do
      respond_with('a;b', 'application/json')
      error = unreadable(configure(mime_type: 'text/csv').things.run)
      expect(error.message).to include("(200): the content type 'text/csv' has no parser. ")
    end

    it 'reads as JSON a type that ends in +json' do
      %w[application/problem+json application/vnd.api+json Application/HAL+JSON application/vnd.x!#$&^_+json].each do |type|
        respond_with('{"id":1}', "#{type}; charset=utf-8")
        expect(configure.things.run.data).to eq('id' => 1)
      end
    end

    it 'reads as JSON a JSON type given with mime_type, in any case' do
      respond_with('{"id":1}', 'text/plain')
      expect(configure(mime_type: 'application/problem+json').things.run.data).to eq('id' => 1)
      expect(configure({}, mime_type: 'application/problem+json').things.run.data).to eq('id' => 1)
      expect(configure.with(mime_type: 'Application/Problem+JSON').things.run.data).to eq('id' => 1)
      expect(configure.things.with(mime_type: 'Application/JSON').run.data).to eq('id' => 1)
    end

    it 'reads as JSON a JSON type given as a Symbol' do
      respond_with('{"id":1}', 'text/plain')
      expect(configure(mime_type: :'application/problem+json').things.run.data).to eq('id' => 1)
      expect(configure({}, mime_type: :'Application/JSON').things.run.data).to eq('id' => 1)
      expect(configure.things.with(mime_type: :'application/vnd.api+json').run.data).to eq('id' => 1)
      expect(configure.things.run.parse(:'application/problem+json')).to eq('id' => 1)
    end

    it 'does not read as JSON a repeated content type, which http.rb gives as one text' do
      [['application/problem+json; charset=utf-8'] * 2, ['application/x-yaml', 'x+json; q=1']].each do |values|
        respond_with('{"id":1}', values)
        response = configure.things.run
        expect(response.headers['Content-Type']).to eq(values)
        expect(unreadable(response).message).to include(' has no parser. ')
      end
      respond_with('{"id":1}', %w[application/json application/json])
      expect(unreadable(configure.things.run).message).to include('the content type "application/json, application/json" has no parser. ')
    end

    it 'reads with the one value of a repeated content type when the others are empty, and shows that one' do
      respond_with('{"id":1}', ['', 'application/json; charset=utf-8'])
      response = configure.things.run
      expect(response.data).to eq('id' => 1)
      expect(response.inspect).to eq('#<ApiRecipes::Response 200 OK application/json>')
    end

    it 'does not read as JSON a type given with a letter that only lower case makes ASCII' do
      respond_with('{"id":1}', 'text/plain')
      error = unreadable(configure.things.with(mime_type: "application/\u{212A}+json").run)
      expect(error.message).to include(' has no parser. ')
      expect(error.message).to be_ascii_only
    end

    it 'reads the content type as bytes: one that is not valid text is shown, and raises nothing else' do
      respond_with('{"id":1}', "text/pl\xFFain".dup.force_encoding('UTF-8'))
      response = configure.things.run
      expect(response.inspect).to eq('#<ApiRecipes::Response 200 OK "text/pl\xFFain">')
      expect(unreadable(response).message).to include('the content type "text/pl\xFFain" has no parser. ')
    end

    it 'leaves a +json type to a parser the application registered with capital letters' do
      type = 'Application/Vnd.Spec-Mixed+json'
      HTTP::MimeType.register_adapter(type, Class.new(HTTP::MimeType::Adapter) { def decode(_text) = { 'mine' => true } })
      respond_with('{"id":1}', 'text/plain')
      expect(configure(mime_type: type).things.run.data).to eq('mine' => true)
      expect(configure.things.run.parse(type)).to eq('mine' => true)
    ensure
      HTTP::MimeType.send(:adapters).delete(type)
    end

    it 'leaves a +json type to the parser the application gave http.rb for it' do
      type = 'application/vnd.spec-only+json'
      HTTP::MimeType.register_adapter(type, Class.new(HTTP::MimeType::Adapter) { def decode(_text) = { 'mine' => true } })
      respond_with('{"id":1}', type)
      expect(configure.things.run.data).to eq('mine' => true)
      respond_with('{"id":1}', 'text/plain')
      expect(configure.things.run.parse(type)).to eq('mine' => true)
      expect(configure.things.run.parse('Application/Vnd.Spec-Only+JSON')).to eq('mine' => true)
      expect(configure(mime_type: :'Application/vnd.spec-only+json').things.run.data).to eq('mine' => true)
    ensure
      HTTP::MimeType.send(:adapters).delete(type)
    end

    it 'names the +json type when the body is not valid JSON' do
      respond_with('{"id":', 'application/problem+json')
      expect(unreadable(configure.things.run).message).to eq("cannot read the data of the response on route '/things' (200): " \
                                                             "the body is not valid 'application/problem+json'. " \
                                                             'Read response.body.to_s')
    end

    it 'reads no other suffix, and no type that only looks like JSON' do
      %w[application/vnd.api+yaml application/jsonx text/x+jsonp application/json+xml a/b/c+json].each do |type|
        respond_with('{"id":1}', type)
        expect(unreadable(configure.things.run).message).to include("the content type '#{type}' has no parser. ")
      end
    end

    it 'gives http.rb no parser for a +json type' do
      respond_with('{"id":1}', 'application/problem+json')
      configure.things.run.data
      expect { HTTP::MimeType['application/problem+json'] }.to raise_error(HTTP::UnsupportedMimeTypeError)
    end

    it 'names a content type that is not a type' do
      respond_with('{"id":1}', 'json')
      expect(unreadable(configure.things.run).message).to eq("cannot read the data of the response on route '/things' (200): " \
                                                             "the content type 'json' has no parser. #{advice}")
    end

    it 'names every value of a repeated content type that is not a type' do
      respond_with('{"id":1}', %w[json yaml])
      response = configure.things.run
      expect(response.headers['Content-Type']).to eq(%w[json yaml])
      expect(unreadable(response).message).to include('(200): the content type "json, yaml" has no parser. ')
    end

    it 'names a content type that is not a type and has bytes that are not text' do
      respond_with('{"id":1}', "js\xFFon ".b)
      expect(unreadable(configure.things.run).message).to include('(200): the content type "js\xFFon" has no parser. ')
    end

    it 'says that there is no content type when the header is blank' do
      ['', ' ', ['', ' ; q=1']].each do |value|
        respond_with('{"id":1}', value)
        expect(unreadable(configure.things.run).message).to include('(200): it has a body and no content type. ')
      end
    end

    it 'raises UnreadableResponse for a body that is not valid JSON' do
      respond_with('{"id":', 'application/json')
      error = unreadable(configure.things.run)
      expect(error.message).to eq("cannot read the data of the response on route '/things' (200): " \
                                  "the body is not valid 'application/json'. Read response.body.to_s")
      expect(error.cause).to be_nil
    end

    it 'raises UnreadableResponse for JSON bytes that are not valid text' do
      ["\xFF\xFE{", " \xFF"].each do |bytes|
        respond_with(bytes.dup.force_encoding('UTF-8'), 'application/json')
        response = configure.things.run
        expect(response.body.to_s.valid_encoding?).to eq(false)
        expect(unreadable(response).message).to include("the body is not valid 'application/json'")
      end
    end

    it 'reads JSON that begins with a line break' do
      respond_with("\n{\"id\":1}", 'application/json')
      expect(configure.things.run.data).to eq('id' => 1)
    end

    it 'names the route in the error that a verify_with gets from data' do
      respond_with('{"id":', 'application/json')
      configure(verify_with: :known?)
      client = Class.new do
        include ApiRecipes
        api :svc

        def known?(response) = response.data.key?('id')
      end
      expect { client.new.svc.things.run }
        .to raise_error(ApiRecipes::UnreadableResponse, /\Acannot read the data of the response on route '\/things' \(200\)/)
    end

    it 'raises it again at every call' do
      respond_with('{"id":', 'application/json')
      response = configure.things.run
      2.times { expect { response.data }.to raise_error(ApiRecipes::UnreadableResponse) }
    end

    it 'says that the body is no longer available when it was already read in parts' do
      respond_with('{"id":1}', 'application/json')
      response = configure.things.run
      response.readpartial
      expect(unreadable(response).message).to eq("cannot read the data of the response on route '/things' (200): " \
                                                 'the body is no longer available: it was read in parts, or reading it failed. ' \
                                                 'Read data before readpartial')
      expect(unreadable(response).cause).to be_nil
    end

    it 'lets a network error through while the body is read' do
      respond_with('{"id":1}', 'application/json')
      response = configure.things.run
      allow(response.original_response.body).to receive(:to_s).and_raise(HTTP::TimeoutError, 'timed out')
      expect { response.data }.to raise_error(HTTP::TimeoutError)
    end

    # The stream of the body fails, and http.rb itself refuses the next read.
    it 'lets a network error through, then says that the body is no longer available' do
      respond_with('{"id":1}', 'application/json')
      response = configure.things.run
      stream = response.original_response.body.instance_variable_get(:@stream)
      allow(stream).to receive(:readpartial).and_raise(HTTP::ConnectionError, 'response body ended prematurely')

      expect { response.data }.to raise_error(HTTP::ConnectionError)
      expect(unreadable(response).message).to include('it was read in parts, or reading it failed')
      expect(unreadable(response).cause).to be_nil
      expect { response.body.to_s }.to raise_error(HTTP::StateError)
    end

    it 'raises UnreadableResponse for the data of an error response that is not JSON' do
      respond_with('<html>Bad Gateway</html>', 'text/html', 502)
      failure = begin
        configure.things.run
      rescue ApiRecipes::ResponseCodeNotAsExpected => e
        e
      end
      expect(unreadable(failure.response).message).to include("on route '/things' (502): the content type 'text/html' has no parser")
    end

    it 'gives nil to a verify_with that reads the data of an empty body' do
      stub_request(:get, url).to_return(status: 204, body: '')
      configure(verify_with: :no_data?)
      client = Class.new do
        include ApiRecipes
        api :svc

        def no_data?(response) = response.data.nil?
      end
      expect(client.new.svc.things.run.success?).to eq(true)
    end
  end

  describe '#fill' do
    let(:user_class) { Struct.new(:login, :id) }

    def response_for(body)
      respond_with(body, 'application/json')
      configure.things.run
    end

    it 'assigns the attributes of a JSON object to the given object' do
      user = response_for('{"login":"octocat","id":1}').fill(user_class.new)
      expect(user.login).to eq('octocat')
      expect(user.id).to eq(1)
    end

    it 'skips the keys the object has no writer for' do
      user = response_for('{"login":"octocat","unknown":true}').fill(user_class.new)
      expect(user.login).to eq('octocat')
    end

    it 'builds one object per element of a JSON array when given a class' do
      users = response_for('[{"login":"a"},{"login":"b"}]').fill(user_class)
      expect(users.map(&:login)).to eq(%w[a b])
      expect(users).to all(be_a(user_class))
    end

    it 'yields the object, the data and the status to a block' do
      yielded = nil
      response_for('{"login":"octocat"}').fill(user_class.new) { |object, data, status| yielded = [object, data, status] }
      expect(yielded[0].login).to eq('octocat')
      expect(yielded[1]).to eq('login' => 'octocat')
      expect(yielded[2].code).to eq(200)
    end

    it 'gives nil and yields nil for an empty body' do
      stub_request(:get, url).to_return(status: 204, body: '')
      yielded = :nothing
      filled = configure.things.run.fill(user_class.new) { |object, data, _status| yielded = [object, data] }
      expect(filled).to be_nil
      expect(yielded).to eq([nil, nil])
    end

    it 'lets an error raised by a setter through' do
      strict = Class.new do
        def login=(_value)
          raise ArgumentError, 'no'
        end
      end
      expect { response_for('{"login":"x"}').fill(strict.new) }.to raise_error(ArgumentError, 'no')
    end
  end

  describe '#parse' do
    it 'reads like data, with the mime_type of the endpoint' do
      respond_with('{"id":1}', 'text/plain')
      expect(configure(mime_type: 'application/json').things.run.parse).to eq('id' => 1)
    end

    it 'reads with the type it is given, before the one of the endpoint' do
      respond_with('{"id":1}', 'text/plain')
      response = configure(mime_type: 'text/csv').things.run
      ['application/json', :json, 'application/problem+json'].each do |type|
        expect(response.parse(type)).to eq('id' => 1)
      end
    end

    it 'takes an empty type as no type' do
      respond_with('{"id":1}', 'application/json')
      expect(configure.things.run.parse('')).to eq('id' => 1)
      expect(configure.things.run.parse(:'')).to eq('id' => 1)
    end

    it 'gives nil for an empty body' do
      respond_with(" \r\n", 'application/json')
      expect(configure.things.run.parse).to be_nil
    end

    it 'takes a String or a Symbol, and refuses anything else before it reads' do
      respond_with('{"id":1}', 'application/json')
      response = configure(mime_type: 'text/csv').things.run
      liar = Class.new do
        def to_str = ''

        def ==(_other) = true
      end.new
      [false, true, 42, [], {}, Object.new, BasicObject.new, liar].each do |type|
        expect { response.parse(type) }.to raise_error(ArgumentError, 'the type given to parse must be a String or a Symbol')
      end
      expect { response.parse(nil) }.to raise_error(ApiRecipes::UnreadableResponse, /'text\/csv' has no parser/)
    end

    it 'raises UnreadableResponse, with the type it was given' do
      respond_with('{"id":1}', 'application/json')
      response = configure.things.run
      expect { response.parse('text/csv') }
        .to raise_error(ApiRecipes::UnreadableResponse, "cannot read the data of the response on route '/things' (200): " \
                                                        "the content type 'text/csv' has no parser. " \
                                                        'Set mime_type on the endpoint or on the api, or read response.body.to_s')
    end

    it 'keeps nothing: data is read by itself, before and after' do
      respond_with('{"id":1}', 'application/json')
      response = configure.things.run
      expect { response.parse('text/csv') }.to raise_error(ApiRecipes::UnreadableResponse)
      expect(response.data).to eq('id' => 1)
      expect(response.parse).to eq('id' => 1)
      expect(response.parse).not_to equal(response.data)
    end
  end

  it 'returns itself from flush, which reads the whole body' do
    respond_with('{"id":1}', 'application/json')
    response = configure.things.run
    expect(response.flush).to equal(response)
    expect { response.readpartial }.to raise_error(HTTP::StateError)
    expect(response.data).to eq('id' => 1)
  end

  it 'tells what it can do' do
    respond_with('{"id":1}', 'application/json')
    response = configure.things.run
    expect(response).to respond_to(:code, :status, :headers, :body, :data, :fill, :success?)
    expect(response).not_to respond_to(:request)
    expect(response.inspect).to eq('#<ApiRecipes::Response 200 OK application/json>')
  end

  it 'shows in inspect a content type that is not a type, as the error of data names it' do
    respond_with('{"id":1}', 'json; charset=utf-8')
    expect(configure.things.run.inspect).to eq('#<ApiRecipes::Response 200 OK json>')
  end

  it 'shows no type in inspect when the response has none' do
    stub_request(:get, url).to_return(status: 204, body: '')
    expect(configure.things.run.inspect).to eq('#<ApiRecipes::Response 204 No Content>')
  end

  it 'returns the cookies of the response as HTTP::Cookie objects' do
    stub_request(:get, url).to_return(status: 200, body: '{}',
                                      headers: { 'Content-Type' => 'application/json', 'Set-Cookie' => 'session=abc; Path=/' })
    cookies = configure.things.run.cookies
    expect(cookies).to all(be_a(HTTP::Cookie))
    expect(cookies.map { |cookie| [cookie.name, cookie.value] }).to eq([%w[session abc]])
  end

  it 'reads headers only through headers, and matches as an Array but not by keys, which would show the request' do
    respond_with('{"id":1}', 'application/json')
    response = configure.things.run
    expect(response).not_to respond_to(:[], :[]=, :deconstruct_keys)
    matched = (response in [200, Hash, '{"id":1}'])
    expect(matched).to eq(true)
  end

  it 'says whether the response passed the rule of the endpoint' do
    respond_with('', 'text/plain', 500)
    expect(configure(on_bad_code: 'ignore').things.run.success?).to eq(false)
  end

  describe '#uri' do
    def build(url, **options)
      request = HTTP::Request.new(verb: :get, uri: url)
      http = HTTP::Response.new(status: 200, version: '1.1', body: '', request: request)
      described_class.new(http, **options)
    end

    it 'returns the uri of the http.rb response when no parameter is hidden' do
      expect(build("#{base_url}/a?k=1&x=2").uri.to_s).to eq("#{base_url}/a?k=1&x=2")
    end

    it 'removes only the hidden query parameter' do
      expect(build("#{base_url}/a?k=1&x=2&y=a%20b", hidden_param: 'k').uri.to_s).to eq("#{base_url}/a?x=2&y=a%20b")
    end

    it 'keeps a pair whose name is not valid percent-encoding, and never raises' do
      expect(build("#{base_url}/a?key=1&%zz=2", hidden_param: 'key').uri.to_s).to eq("#{base_url}/a?%zz=2")
      expect(build("#{base_url}/a?%zz=2&%", hidden_param: 'key').uri.to_s).to eq("#{base_url}/a?%zz=2&%")
    end

    it 'removes every pair of the hidden parameter, also when its name is percent-encoded' do
      expect(build("#{base_url}/a?key=1&x=2&key=3&ke%79=4", hidden_param: 'key').uri.to_s).to eq("#{base_url}/a?x=2")
    end

    it 'drops the query when the hidden parameter is the only one' do
      expect(build("#{base_url}/a?k=1", hidden_param: :k).uri.to_s).to eq("#{base_url}/a")
    end

    it 'leaves a uri without that parameter alone' do
      expect(build("#{base_url}/a?x=2", hidden_param: 'k').uri.to_s).to eq("#{base_url}/a?x=2")
    end
  end
end

require 'spec_helper'

# What a server can do through its answers, seen from the DSL.
describe 'Responses through the DSL' do
  let(:json) { { 'Content-Type' => 'application/json' } }
  let(:account) do
    Class.new do
      attr_accessor :login, :role, :admin
      attr_reader :secret

      private

      def secret=(value)
        @secret = value
      end
    end
  end

  before do
    configure_test_apis(svc: { host: 'api.example.test', endpoints: { users: nil } })
    global_values(svc: { authorization: 'Bearer SECRET' })
  end

  def answer(body, headers: json)
    stub_request(:get, "#{base_url}/users").to_return(status: 200, body: body, headers: headers)
  end

  describe 'a redirect' do
    let(:evil) { { status: 302, headers: { 'Location' => 'https://evil.test/steal' } } }

    before do
      stub_request(:get, 'https://evil.test/steal').to_return(status: 200, body: '{}')
      stub_request(:get, "#{base_url}/users").to_return(evil)
    end

    it 'is not followed unless the request asks for it' do
      expect { ApiRecipes.svc.users.run }.to raise_error(ApiRecipes::ResponseCodeNotAsExpected)
      expect(WebMock).not_to have_requested(:get, 'https://evil.test/steal')
    end

    it 'does not take the credential, the header named by auth or the cookie to another origin' do
      ApiRecipes.svc.users(follow: true, headers: { 'Cookie' => 'session=1' }).run
      ApiRecipes.svc.users(follow: { max_hops: 3 }, headers: { 'Cookie' => 'session=1' }).run
      expect(WebMock).to have_requested(:get, 'https://evil.test/steal')
        .with { |request| !request.headers.key?('Authorization') && !request.headers.key?('Cookie') }.twice
    end

    it 'does not take the header named by auth to another origin, nor give it back on the way home' do
      ApiRecipes.reset!
      configure_test_apis(svc: { host: 'api.example.test', auth: { type: 'header', name: 'X-Api-Key' }, endpoints: { users: nil } })
      global_values(svc: { authorization: 'SECRET' })
      stub_request(:get, 'https://evil.test/steal')
        .to_return(status: 302, headers: { 'Location' => 'https://api.example.test/back' })
      stub_request(:get, 'https://api.example.test/back').to_return(status: 200, body: '{}')
      ApiRecipes.svc.users(follow: true).run
      expect(WebMock).to have_requested(:get, "#{base_url}/users").with(headers: { 'X-Api-Key' => 'SECRET' })
      %w[https://evil.test/steal https://api.example.test/back].each do |url|
        expect(WebMock).to have_requested(:get, url).with { |request| !request.headers.key?('X-Api-Key') }
      end
    end

    it 'does not take a credential sent in the query to another origin' do
      ApiRecipes.reset!
      configure_test_apis(svc: { host: 'api.example.test', auth: { type: 'query', name: 'key' }, endpoints: { users: nil } })
      global_values(svc: { authorization: 'SECRET' })
      stub_request(:get, %r{\Ahttps://api\.example\.test/users})
        .to_return(status: 302, headers: { 'Location' => 'https://evil.test/steal?key=SECRET&x=1' })
      stub_request(:get, %r{\Ahttps://evil\.test/steal}).to_return(status: 200, body: '{}')
      ApiRecipes.svc.users(follow: true).run
      expect(WebMock).to have_requested(:get, 'https://evil.test/steal').with(query: { 'x' => '1' })
      expect(WebMock).not_to have_requested(:get, /evil\.test.*SECRET/)
    end

    it 'refuses a follow value that http.rb would take, before anything is sent' do
      fetcher = Object.new
      def fetcher.fetch(_key, default = nil) = default
      [fetcher, 'yes', 1, [], { unknown: 1 }, { max_hops: '2' }].each do |follow|
        expect { ApiRecipes.svc.users(follow: follow).run }.to raise_error(ApiRecipes::ConfigurationError)
      end
      expect(WebMock).not_to have_requested(:any, /.*/)
    end
  end

  describe 'fill' do
    it 'calls only the public writers that match a plain attribute name' do
      answer('{"login":"a","secret":"x","Role":"r","instance_eval":"1","__send__":"2","login ":"b","a.b":"c","admin\n":"d"}')
      filled = ApiRecipes.svc.users.run.fill(account.new)
      expect(filled.login).to eq('a')
      expect(filled.secret).to be_nil
      expect(filled.role).to be_nil
      expect(filled.admin).to be_nil
    end

    it 'limits a list of objects with only and except, in every form' do
      answer('[{"login":"a","role":"admin"},{"login":"b","role":"admin"}]')
      [{ only: :login }, { only: 'login' }, { only: %w[login] }, { except: :role }, { except: 'role' }, { except: %w[role] }].each do |limit|
        filled = ApiRecipes.svc.users.run.fill(account, **limit)
        expect(filled.map(&:login)).to eq(%w[a b])
        expect(filled.map(&:role)).to eq([nil, nil])
      end
    end

    it 'ignores what is not an object or a list of objects' do
      answer('"text"')
      expect(ApiRecipes.svc.users.run.fill(account.new)).to be_nil
      answer('[1,"x",null]')
      expect(ApiRecipes.svc.users.run.fill(account).map(&:login)).to eq([nil, nil, nil])
    end
  end

  describe 'data' do
    it 'never builds Ruby objects from a body' do
      answer('{"json_class":"Gem::Installer","login":"a"}')
      expect(ApiRecipes.svc.users.run.data).to eq('json_class' => 'Gem::Installer', 'login' => 'a')
    end

    it 'does not read a type that http.rb has no parser for, and so never reads YAML' do
      answer("--- !ruby/object:Gem::Installer\nlogin: a\n", headers: { 'Content-Type' => 'application/x-yaml' })
      expect { ApiRecipes.svc.users.run.data }.to raise_error(ApiRecipes::UnreadableResponse)
    end

    it 'does not read YAML even when the type is forced with mime_type' do
      answer("--- !ruby/object:Gem::Installer\nlogin: a\n")
      expect { ApiRecipes.svc.users.with(mime_type: 'application/x-yaml').run.data }
        .to raise_error(ApiRecipes::UnreadableResponse)
    end

    it 'does not read YAML through parse, whatever type it is given' do
      answer("--- !ruby/object:Gem::Installer\nlogin: a\n")
      response = ApiRecipes.svc.users.run
      [:yaml, 'application/x-yaml', 'application/yaml', 'text/yaml', 'application/x+yaml'].each do |type|
        expect { response.parse(type) }.to raise_error(ApiRecipes::UnreadableResponse, /has no parser/)
      end
      expect { response.parse('application/x-yaml+json') }.to raise_error(ApiRecipes::UnreadableResponse, /is not valid/)
    end

    def unreadable(response)
      response.data
      nil
    rescue ApiRecipes::UnreadableResponse => e
      e
    end

    it 'says nothing of the body, of the query string or of the credential when it cannot read a body' do
      stub_request(:get, "#{base_url}/users").with(query: { 'q' => 'QUERY-MARK' })
                                             .to_return(status: 200, body: '{"token":BODY-MARK}', headers: json)
      error = unreadable(ApiRecipes.svc.users(params: { q: 'QUERY-MARK' }).run)

      expect(error.cause).to be_nil
      [error.message, error.full_message, error.detailed_message, error.inspect].each do |shown|
        expect(shown).not_to include('BODY-MARK')
        expect(shown).not_to include('QUERY-MARK')
        expect(shown).not_to include('SECRET')
      end
    end

    it 'shows a content type sent by the server as text a terminal does not obey' do
      answer('x', headers: { 'Content-Type' => "text/\e[31mplain" })
      message = unreadable(ApiRecipes.svc.users.run).message
      expect(message).not_to include("\e")
      expect(message).to include('text/\e[31mplain')
    end

    it 'shows as it is only a content type made of the characters of a type' do
      { "text/\u202Eplain" => '\xE2\x80\xAE', "text/\u009Bplain" => '\xC2\x9B',
        "text/plain'. Set mime_type to 'evil" => %q("text/plain'. set mime_type to 'evil") }.each do |type, shown|
        answer('x', headers: { 'Content-Type' => type })
        message = unreadable(ApiRecipes.svc.users.run).message
        expect(message).to be_ascii_only
        expect(message).to include(shown)
      end
    end

    it 'cuts the bytes of a long content type, before it escapes them' do
      answer('x', headers: { 'Content-Type' => "text/#{"\u{1F600}" * 100}" })
      expect(unreadable(ApiRecipes.svc.users.run).message.length).to be < 600

      answer('x')
      given = ApiRecipes.svc.users.with(mime_type: "text/#{"\u00E9" * 300}").run
      expect(unreadable(given).message.length).to be < 600
    end

    it 'says nothing of the body from parse, which is not the one of http.rb' do
      answer('{"token":BODY-MARK}')
      response = ApiRecipes.svc.users.run
      [[], ['application/json'], [:json]].each do |arguments|
        expect { response.parse(*arguments) }.to raise_error(ApiRecipes::UnreadableResponse) do |error|
          expect(error.cause).to be_nil
          [error.message, error.full_message, error.detailed_message, error.inspect].each do |shown|
            expect(shown).not_to include('BODY-MARK')
            expect(shown).not_to include('SECRET')
          end
        end
      end
    end

    it 'escapes and cuts a content type that is not a type, which has no slash' do
      answer('x', headers: { 'Content-Type' => "js\e[31mon" })
      message = unreadable(ApiRecipes.svc.users.run).message
      expect(message).not_to include("\e")
      expect(message).to include('js\e[31mon')

      answer('x', headers: { 'Content-Type' => 'a' * 300 })
      message = unreadable(ApiRecipes.svc.users.run).message
      expect(message).to include("#{'a' * 100}...")
      expect(message).not_to include('a' * 101)

      answer('x', headers: { 'Content-Type' => "js\xE2\x80\xAEon".b })
      message = unreadable(ApiRecipes.svc.users.run).message
      expect(message).to be_ascii_only
      expect(message).to include('"js\xE2\x80\xAEon"')
    end

    it 'shows no parameter of a content type that is not a type' do
      [['multipart; boundary=PARAM-MARK', "'multipart'"], ['multipart; boundary=PARAM-MARK/x', "'multipart'"],
       ['text/plain; boundary=PARAM-MARK', "'text/plain'"], [['json; a=PARAM-MARK', 'yaml;PARAM-MARK'], '"json, yaml"'],
       [['json; a=PARAM-MARK', 'x/yaml; b=PARAM-MARK'], '"json, x/yaml"']].each do |value, shown|
        answer('x', headers: { 'Content-Type' => value })
        response = ApiRecipes.svc.users.run
        message = unreadable(response).message
        expect(message).to include("the content type #{shown} has no parser")
        [message, response.inspect].each { |text| expect(text.downcase).not_to include('param-mark') }
      end
    end

    it 'shows the content type in inspect as text a terminal does not obey, and cut' do
      { "text/\e[31mplain" => '#<ApiRecipes::Response 200 OK "text/\e[31mplain">',
        "text/\u{202E}plain" => '#<ApiRecipes::Response 200 OK "text/\xE2\x80\xAEplain">',
        "text/#{'a' * 300}" => "#<ApiRecipes::Response 200 OK text/#{'a' * 95}...>" }.each do |type, shown|
        answer('x', headers: { 'Content-Type' => type })
        expect(ApiRecipes.svc.users.run.inspect).to eq(shown)
      end
    end

    it 'cuts a long content type sent by the server' do
      answer('x', headers: { 'Content-Type' => "text/#{'a' * 300}" })
      message = unreadable(ApiRecipes.svc.users.run).message
      expect(message).to include("text/#{'a' * 95}...")
      expect(message).not_to include('a' * 96)
    end
  end

  it 'sets a timeout of 3 seconds on every request, and no request has none' do
    answer('{}')
    expect_timeout(3)
    ApiRecipes.svc.users.run
  end

  it 'refuses a timeout that would remove the limit, and nil falls back to the default' do
    answer('{}')
    [0, -1, '1', Float::INFINITY, Float::NAN].each do |value|
      expect { ApiRecipes.svc.users.with(timeout: value) }.to raise_error(ApiRecipes::ConfigurationError)
      expect { ApiRecipes.svc.with(timeout: value) }.to raise_error(ApiRecipes::ConfigurationError)
    end
    expect_timeout(3)
    ApiRecipes.svc.with(timeout: nil).users.run
  end
end

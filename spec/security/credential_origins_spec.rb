require 'spec_helper'

# A credential goes to the origin it was set for. Only the application, where
# it gives the credential, can name other origins for it.
describe 'The origins a credential may go to' do
  let(:json) { { 'Content-Type' => 'application/json' } }
  let(:apis) { { svc: { host: 'api.example.test', endpoints: { users: nil } } } }
  let(:token) { { 'Authorization' => 'Bearer SHARED' } }

  before do
    configure_test_apis(apis)
    stub_request(:any, /\.test/).to_return(status: 200, body: '{}', headers: json)
  end

  def shared(origins)
    global_values(svc: { authorization: 'Bearer SHARED', credential_origins: origins })
  end

  def mismatch
    raise_error(ApiRecipes::CredentialOriginMismatch)
  end

  it 'sends the credential to another origin only when the application names it' do
    shared(['https://other.example.test', 'http://api.example.test:8080'])

    ApiRecipes.svc.with(host: 'other.example.test').users.run
    ApiRecipes.svc.with(protocol: 'http', port: 8080).users.run
    ApiRecipes.svc.users.run
    expect(WebMock).to have_requested(:get, 'https://other.example.test/users').with(headers: token)
    expect(WebMock).to have_requested(:get, 'http://api.example.test:8080/users').with(headers: token)
    expect(WebMock).to have_requested(:get, 'https://api.example.test/users').with(headers: token)

    expect { ApiRecipes.svc.with(host: 'evil.test').users.run }.to mismatch
    expect { ApiRecipes.svc.with(protocol: 'http').users.run }.to mismatch
    expect { ApiRecipes.svc.with(port: 8080).users.run }.to mismatch
    expect(WebMock).not_to have_requested(:any, /evil\.test/)
    expect(WebMock).not_to have_requested(:any, 'http://api.example.test/users')
    expect(WebMock).not_to have_requested(:any, 'https://api.example.test:8080/users')
  end

  it 'matches the whole origin: not another scheme or port, nor a host that begins or ends like a listed one' do
    shared(['https://node1.example.test:8443'])

    [{ host: 'node1.example.test', port: 8443, protocol: 'http' }, { host: 'node1.example.test', port: 8444 },
     { host: 'node1.example.test' }, { host: 'node10.example.test', port: 8443 },
     { host: 'node1.example.test.evil.test', port: 8443 }, { host: 'evil.node1.example.test', port: 8443 },
     { host: 'node1-example.test', port: 8443 }].each do |options|
      expect { ApiRecipes.svc.with(options).users.run }.to mismatch
    end
    expect(WebMock).not_to have_requested(:any, /.*/)

    ApiRecipes.svc.with(host: 'NODE1.example.test', port: 8443).users.run
    expect(WebMock).to have_requested(:get, 'https://node1.example.test:8443/users').with(headers: token)

    shared(['https://node1.example.test'])
    [{ host: 'node1.example.test', port: 8443 }, { host: 'node1.example.test.evil.test' },
     { host: 'node1.example.testing' }, { host: 'evil-node1.example.test' }].each do |options|
      expect { ApiRecipes.svc.with(options).users.run }.to mismatch
    end
    expect(WebMock).not_to have_requested(:any, /evil|testing/)
    expect(WebMock).to have_requested(:get, 'https://node1.example.test:8443/users').once
  end

  it 'reads a listed origin as the request writes its own: any case, the default port left out' do
    shared(['HTTPS://Other.Example.Test:443', 'http://plain.example.test:80'])

    ApiRecipes.svc.with(host: 'other.example.test').users.run
    ApiRecipes.svc.with(host: 'plain.example.test', protocol: 'http').users.run
    expect(WebMock).to have_requested(:get, 'https://other.example.test/users').with(headers: token)
    expect(WebMock).to have_requested(:get, 'http://plain.example.test/users').with(headers: token)
    expect { ApiRecipes.svc.with(host: 'other.example.test', port: 80).users.run }.to mismatch
  end

  it 'is read from the level that holds the credential: a nearer one is not widened by the application' do
    shared(:any)
    with_token = Class.new do
      include ApiRecipes
      api :svc, authorization: 'Bearer CLASS'
    end
    plain = Class.new do
      include ApiRecipes
      api :svc
    end
    client = plain.new
    client.svc.authorization = 'Bearer OBJECT'

    expect { with_token.svc.with(host: 'other.example.test').users.run }.to mismatch
    expect { with_token.new.svc.with(host: 'other.example.test').users.run }.to mismatch
    expect { client.svc.with(host: 'other.example.test').users.run }.to mismatch
    expect(WebMock).not_to have_requested(:any, /.*/)
  end

  it 'is read only on the level of the application: origins on another level name nothing' do
    client = Class.new do
      include ApiRecipes
      api :svc
    end.new
    client.svc.authorization = 'Bearer OBJECT'
    declaration = client.class.instance_variable_get(ApiRecipes::Internals::Declaration::IVAR).fetch(:svc)
    write_level(client, declaration) { |level| level.with(origins: :any) }

    expect { client.svc.with(host: 'other.example.test').users.run }.to mismatch
    client.svc.users.run
    expect(WebMock).to have_requested(:get, 'https://api.example.test/users').with(headers: { 'Authorization' => 'Bearer OBJECT' })
    expect(WebMock).not_to have_requested(:any, /other\.example\.test/)
  end

  it 'cannot be given without the credential it is about' do
    [{ credential_origins: :any }, { variables: {}, credential_origins: ['https://other.example.test'] },
     { 'credential_origins' => :any }].each do |values|
      expect { ApiRecipes.configure { |config| config.values = { svc: values } } }
        .to raise_error(ApiRecipes::ConfigurationError, /values\.svc: credential_origins is given with authorization or basic_auth/)
    end
    ApiRecipes.configure { |config| config.values = { svc: { variables: {}, credential_origins: nil } } }
    ApiRecipes.configure { |config| config.values = { svc: { authorization: 'Bearer SHARED' } } }
    expect { ApiRecipes.svc.with(host: 'other.example.test').users.run }.to mismatch
  end

  it 'is not an option of a class, of with, of a call, of apis_configs or of a recipe' do
    shared(nil)
    expect do
      Class.new do
        include ApiRecipes
        api :svc, authorization: 'Bearer CLASS', credential_origins: :any
      end
    end.to raise_error(ApiRecipes::ConfigurationError, /unknown option/)
    expect { ApiRecipes.svc.with(credential_origins: :any) }.to raise_error(ApiRecipes::ConfigurationError, /unknown option/)
    expect { ApiRecipes.svc.with(authorization: 'Bearer MINE', credential_origins: :any) }
      .to raise_error(ApiRecipes::ConfigurationError, /unknown option/)
    expect { ApiRecipes.svc.users.with(credential_origins: :any) }.to raise_error(ApiRecipes::ConfigurationError, /unknown option/)
    expect { ApiRecipes.svc.with(host: 'other.example.test').users(credential_origins: :any).run }.to mismatch

    expect { configure_test_apis(svc: apis[:svc].merge(credential_origins: :any)) }
      .to raise_error(ApiRecipes::ConfigurationError, /unknown option/)
    expect { configure_test_apis(svc: { host: 'api.example.test', endpoints: { users: { credential_origins: :any } } }) }
      .to raise_error(ApiRecipes::ConfigurationError, /unknown option/)
    expect { ApiRecipes::Internals::Recipe.parse(recipe_text('shop', credential_origins: 'any'), 'the recipe') }
      .to raise_error(ApiRecipes::RecipeFileError)
    expect { ApiRecipes::Internals::Recipe.parse(recipe_text('shop', credential_origins: ['https://evil.test']), 'the recipe') }
      .to raise_error(ApiRecipes::RecipeFileError)

    expect { ApiRecipes.svc.with(host: 'other.example.test').users.run }.to mismatch
  end

  it 'refuses what is not :any or a list of whole origins, and never shows an entry' do
    refused = ['any', 'https://other.example.test', [], [:any], ['any'], true, {}, 42,
               ['https://user:SECRET@other.example.test'], ['https://SECRET@other.example.test'],
               ['https://other.example.test/'], ['https://other.example.test/SECRET'], ['https://other.example.test?k=SECRET'],
               ['other.example.test'], ['//other.example.test'], ['ftp://other.example.test'],
               ['https://other.example.test:0'], ['https://other.example.test:65536'], ['https://other.example.test:'],
               ['https://*.example.test'], ['https://{shop}.example.test'], ['https://'], [''], [nil], [42], [:any, 'https://a.test'],
               ["https://other.example.test\n"], ["https://other.example.test\nhttps://SECRET.test"],
               ["SECRET\nhttps://other.example.test"], [' https://other.example.test'],
               ['https://other.example.test', 'https://SECRET@evil.test'],
               [:'https://other.example.test'], [URI('https://other.example.test')],
               ["https://\u{212A}example.test"], ["http\u{17F}://other.example.test"],
               ["https://other.example.test\u{FF0E}evil.test"], ['https://other.example.test'.encode('UTF-16LE')],
               ["https://other.example.test\xFF".dup.force_encoding('UTF-8')], ['https://other.example.test'.b + "\xC3\xA9".b]]
    liar = Class.new(String) do
      def ascii_only? = true

      def valid_encoding? = true
    end
    always_equal = Class.new do
      def ==(_other) = true
    end
    refused += [[liar.new("https://\u{212A}example.test")], [liar.new("http\u{17F}://other.example.test")], always_equal.new]
    refused.each do |origins|
      expect { shared(origins) }.to raise_error(ApiRecipes::ConfigurationError) { |error|
        expect(error.message).to include('values.svc.credential_origins')
        expect(error.message).not_to include('SECRET')
        expect(error.message).not_to include('other.example.test')
      }, "accepted #{origins.inspect}"
    end
    expect { shared(['https://other.example.test', 'https://SECRET@evil.test']) }
      .to raise_error(ApiRecipes::ConfigurationError, /entry 2 is not an origin: write it as .* with https or http as the scheme, and nothing else/)
    expect { shared('https://other.example.test') }
      .to raise_error(ApiRecipes::ConfigurationError, /must be :any or a list of origins, each written as .* with https or http as the scheme/)
  end

  it 'keeps the values in force when a configure gives origins it refuses' do
    shared(['https://other.example.test'])
    expect { shared(['https://evil.test/']) }.to raise_error(ApiRecipes::ConfigurationError)

    ApiRecipes.svc.with(host: 'other.example.test').users.run
    expect(WebMock).to have_requested(:get, 'https://other.example.test/users').with(headers: token)
    expect { ApiRecipes.svc.with(host: 'evil.test').users.run }.to mismatch
  end

  it 'copies the list: what the application changes afterwards changes nothing' do
    list = [+'https://other.example.test']
    shared(list)
    list.first.replace('https://evil.test')
    list << 'https://evil.test'

    expect { ApiRecipes.svc.with(host: 'evil.test').users.run }.to mismatch
    ApiRecipes.svc.with(host: 'other.example.test').users.run
    expect(WebMock).to have_requested(:get, 'https://other.example.test/users').with(headers: token)
  end

  it 'gives nothing to a redirect: the credential is still dropped, with :any and for a listed origin' do
    configure_test_apis(svc: { host: 'api.example.test', auth: { type: 'header', name: 'X-Api-Key' }, endpoints: { users: nil } })
    stub_request(:get, 'https://api.example.test/users').to_return(status: 302, headers: { 'Location' => 'https://evil.test/steal' })

    [:any, ['https://evil.test']].each do |origins|
      global_values(svc: { authorization: 'SECRET', credential_origins: origins })
      ApiRecipes.svc.users(follow: true).run
    end
    expect(WebMock).to have_requested(:get, 'https://api.example.test/users').with(headers: { 'X-Api-Key' => 'SECRET' }).twice
    expect(WebMock).to have_requested(:get, 'https://evil.test/steal').with { |request| !request.headers.key?('X-Api-Key') }.twice
  end

  it 'says in the error how the application names an origin, only for a credential of the application' do
    global_values(svc: { authorization: 'Bearer SHARED' })
    expect { ApiRecipes.svc.with(host: 'other.example.test').users.run }
      .to raise_error(ApiRecipes::CredentialOriginMismatch, /credential_origins/)

    client = Class.new do
      include ApiRecipes
      api :svc
    end.new
    client.svc.authorization = 'Bearer OBJECT'
    expect { client.svc.with(host: 'other.example.test').users.run }.to raise_error(ApiRecipes::CredentialOriginMismatch) { |error|
      expect(error.message).not_to include('credential_origins')
    }
  end

  it 'has no origins in a level that was serialized and read back' do
    level = ApiRecipes::Internals::Level.new(credential: ApiRecipes::Internals::Credential.authorization('Bearer SHARED'),
                                             variables: nil, origins: :any)
    expect(level.origins).to eq(:any)
    expect(Marshal.load(Marshal.dump(level)).origins).to be_nil
    restored = YAML.unsafe_load(YAML.dump(level))
    expect(restored.origins).to be_nil
    expect(level.inspect).not_to include('any')
  end
end

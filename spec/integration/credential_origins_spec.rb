require 'spec_helper'

# One credential for the nodes of a cluster: the application gives it once,
# and says which other origins it may go to.
describe 'credential_origins in config.values' do
  let(:json) { { 'Content-Type' => 'application/json' } }
  let(:login) { %w[guest SECRET] }
  let(:credential) { { user: 'guest', pass: 'SECRET' } }

  before do
    configure_test_apis(broker: { host: '{node}.example.test', port: '{port}',
                                  variables: { node: { default: 'node1' }, port: { default: 15_672 } },
                                  endpoints: { overview: nil } })
    stub_request(:any, /example\.test/).to_return(status: 200, body: '{}', headers: json)
  end

  def values(more = {})
    global_values(broker: { basic_auth: credential }.merge(more))
  end

  def other_node = ApiRecipes.broker.with(variables: { node: 'node2', port: 15_673 }).overview

  it 'is not needed for the origin the credential was given for' do
    values
    ApiRecipes.broker.overview.run
    expect(WebMock).to have_requested(:get, 'https://node1.example.test:15672/overview').with(basic_auth: login)
  end

  it 'without it, the credential does not follow a variable to another node' do
    values
    expect { other_node.run }.to raise_error(ApiRecipes::CredentialOriginMismatch)
    values(credential_origins: nil)
    expect { other_node.run }.to raise_error(ApiRecipes::CredentialOriginMismatch)
    expect(WebMock).not_to have_requested(:any, /.*/)
  end

  it 'sends the credential to every node with :any, plain http included' do
    values(credential_origins: :any)
    other_node.run
    ApiRecipes.broker.with(protocol: 'http', host: 'elsewhere.example.test').overview.run
    expect(WebMock).to have_requested(:get, 'https://node2.example.test:15673/overview').with(basic_auth: login)
    expect(WebMock).to have_requested(:get, 'http://elsewhere.example.test:15672/overview').with(basic_auth: login)
  end

  it 'sends the credential to the nodes of the list, and to the one it was given for' do
    values(credential_origins: ['https://node2.example.test:15673', 'https://node2.example.test:15673'])
    other_node.run
    ApiRecipes.broker.overview.run
    expect(WebMock).to have_requested(:get, 'https://node2.example.test:15673/overview').with(basic_auth: login)
    expect(WebMock).to have_requested(:get, 'https://node1.example.test:15672/overview').with(basic_auth: login)
    expect { ApiRecipes.broker.with(variables: { node: 'node3' }).overview.run }
      .to raise_error(ApiRecipes::CredentialOriginMismatch)
  end

  it 'takes the key as a String too, next to authorization or basic_auth' do
    global_values(broker: { 'basic_auth' => credential, 'credential_origins' => ['https://node2.example.test:15673'] })
    other_node.run
    expect(WebMock).to have_requested(:get, 'https://node2.example.test:15673/overview').with(basic_auth: login)
  end

  it 'holds for an object and a class that have no credential of their own' do
    values(credential_origins: ['https://node2.example.test:15672'])
    client_class = Class.new do
      include ApiRecipes
      api :broker
    end
    client = client_class.new
    client.broker.variables = { node: 'node2' }

    client.broker.overview.run
    client_class.broker.with(variables: { node: 'node2' }).overview.run
    expect(WebMock).to have_requested(:get, 'https://node2.example.test:15672/overview').with(basic_auth: login).twice
    client.broker.variables = { node: 'node3' }
    expect { client.broker.overview.run }.to raise_error(ApiRecipes::CredentialOriginMismatch)
  end

  it 'is forgotten by a configure that gives the credential without it' do
    values(credential_origins: :any)
    values
    expect { other_node.run }.to raise_error(ApiRecipes::CredentialOriginMismatch)
  end

  it 'does not show in the configuration, in the api or in the endpoint' do
    values(credential_origins: ['https://node2.example.test:15673'])
    [ApiRecipes.configuration.inspect, ApiRecipes.broker.inspect, ApiRecipes.broker.overview.inspect,
     ApiRecipes.broker.definition.inspect].each do |shown|
      expect(shown).not_to include('node2')
      expect(shown).not_to include('SECRET')
    end
  end
end

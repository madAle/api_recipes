require 'spec_helper'

describe 'A variable whose value spans several segments, {*name}' do
  let(:json) { { 'Content-Type' => 'application/json' } }
  let(:svc) do
    { host: 'api.example.test', base_url: '{*api_path}', variables: { api_path: { default: 'api' } },
      default_headers: { 'X-A' => '{*x}' },
      endpoints: { overview: nil, files: { path: '/files/{*dir}' } } }
  end

  before do
    configure_test_apis(svc: svc, mixed: { host: 'api.example.test', base_url: '{p}', endpoints: { files: { path: '/{*p}' } } })
    stub_request(:any, /example\.test/).to_return(status: 200, body: '{}', headers: json)
  end

  def path_of(endpoint) = endpoint.url.path

  it 'takes the default' do
    expect(path_of(ApiRecipes.svc.overview)).to eq('/api/overview')
  end

  it 'takes a prefix of several segments from config.values' do
    global_values(svc: { variables: { api_path: 'rabbitmq/api' } })
    expect(ApiRecipes.svc.overview.url.to_s).to eq('https://api.example.test/rabbitmq/api/overview')
  end

  it 'takes it from api in a class and from an object' do
    klass = Class.new do
      include ApiRecipes
      api :svc, variables: { api_path: 'x/api' }
    end
    expect(path_of(klass.svc.overview)).to eq('/x/api/overview')
    object = klass.new
    object.svc.variables = { api_path: 'y/api' }
    expect(path_of(object.svc.overview)).to eq('/y/api/overview')
  end

  it 'with(base_url:) takes {*name}' do
    expect(path_of(ApiRecipes.svc.with(base_url: '{*api_path}/v2', variables: { api_path: 'a/b' }).overview)).to eq('/a/b/v2/overview')
    expect { ApiRecipes.svc.with(base_url: '{*api_path}/v2', variables: { api_path: 'a/../b' }).overview.url }
      .to raise_error(ApiRecipes::InvalidVariable, /api_path/)
  end

  it 'says that a value starts, ends or has two slashes in a row when it does' do
    ['/rabbitmq/api', 'rabbitmq/api/', 'rabbitmq//api'].each do |value|
      expect { ApiRecipes.svc.with(variables: { api_path: value }).overview.url }
        .to raise_error(ApiRecipes::InvalidVariable,
                        "invalid value for variable 'api_path' of api 'svc': must be one or more segments, " \
                        'none of them empty, "." or "..": no slash at the start or at the end, and no two in a row')
    end
  end

  it 'takes a Symbol and a number' do
    expect(path_of(ApiRecipes.svc.with(variables: { api_path: :api }).overview)).to eq('/api/overview')
    expect(path_of(ApiRecipes.svc.with(variables: { api_path: 2 }).overview)).to eq('/2/overview')
  end

  it 'reads {*name} in the path of an endpoint' do
    expect(path_of(ApiRecipes.svc.with(variables: { dir: 'a/b' }).files)).to eq('/api/files/a/b')
  end

  it 'applies to one name the rule of each place' do
    expect(path_of(ApiRecipes.mixed.with(variables: { p: 'a/b' }).files)).to eq('/a%2Fb/a/b')
  end

  it 'keeps {*name} as text in a header' do
    ApiRecipes.svc.overview.run
    expect(WebMock).to have_requested(:get, 'https://api.example.test/api/overview').with(headers: { 'X-A' => '{*x}' })
    expect { global_values(svc: { variables: { x: 'y' } }) }.to raise_error(ApiRecipes::ConfigurationError, /'x'/)
  end

  it 'sends the request to the prefixed path' do
    global_values(svc: { variables: { api_path: 'rabbitmq/api' } })
    ApiRecipes.svc.overview.run
    expect(WebMock).to have_requested(:get, 'https://api.example.test/rabbitmq/api/overview')
  end

  it 'shows {*name} as written' do
    expect(ApiRecipes.svc.definition.base_url).to eq('{*api_path}')
    files = ApiRecipes.svc.definition.routes.find { |route| route.url.end_with?('/files/{*dir}') }
    expect(files.url).to end_with('/{*api_path}/files/{*dir}')
  end
end

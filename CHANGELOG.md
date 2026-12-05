## Version 3.0.0.beta7

The seventh pre-release of 3.0 has one format of portable recipes: a recipe
that uses `{*name}` is of format 1, like every other.

- A portable recipe that uses `{*name}` is of format 1, like every other
  recipe: format 2 is gone, and a recipe that declares it is refused as a
  format that this version does not know. `api_recipes convert` writes
  format 1. A recipe of format 2 written for 3.0.0.beta6 needs `format: 1`,
  or no `format`, and this version: 3.0.0.beta6 refuses a recipe of format 1
  that uses `{*name}`.

## Version 3.0.0.beta6

The sixth pre-release of 3.0 lets a recipe put its API under a prefix that
the application gives, with a `{*name}` variable of several segments and
recipe format 2, and `convert` uses it where 2.x put the value of a tag.
`data` and `parse` give `nil` for an empty body, read a `+json` type as JSON
and raise `ApiRecipes::UnreadableResponse` for a body they cannot read, and
`credential_origins` lets the credential of the application go to other
origins that the application names.

- `response.data` gives `nil` for an empty body, whatever the status and the
  `Content-Type`: a `204 No Content` no longer raises. A body that `data`
  cannot read (no `Content-Type`, a type that http.rb has no parser for, JSON
  that is not valid) raises the new `ApiRecipes::UnreadableResponse`, which
  has `path` and `response`. Its message gives the status and the type, when
  there is one, and never quotes the body as the error of http.rb did. A body
  that is no longer there, read with `readpartial` or lost to a failed read,
  raises it too. **It is not an `HTTP::Error`: a `rescue HTTP::Error` around
  `data`, around `fill`, or around a `run` whose `verify_with` reads `data`
  no longer catches it.** An error of the network while the body arrives is
  raised as it is.
  `api_recipes upgrade` lists the change among those it cannot find.
- `response.data` reads as JSON a type that ends in `+json`, like
  `application/problem+json`, whether the server sends it or `mime_type` gives
  it, unless the application gave http.rb a parser for that type. A JSON type
  given with `mime_type` is read in any case of its letters.
- `response.parse` is no longer the method of http.rb, whose error quotes the
  body. It reads the body as `data` does, with the type it is given, a String
  or a Symbol, and keeps nothing: `nil` for an empty body,
  `ApiRecipes::UnreadableResponse` for one it cannot read. **A `rescue
  HTTP::Error` around `response.parse` no longer catches it.** The method of
  http.rb is `response.original_response.parse`.
- The error of `data` names a `Content-Type` that is not a type, like `json`,
  without its parameters, instead of saying that there is none.
- `response.inspect` shows the type of the response cut at 100 bytes, and
  escaped when it is not made of the characters of a type. A response with no
  `Content-Type` ends with its status.
- `response.flush` returns the response of the gem, not the one of http.rb,
  which holds the request.
- `config.values` takes `credential_origins` next to the credential of an API:
  a list of whole origins, like `https://host:port`, that the credential may
  also be sent to, or `:any`. One credential can then follow a variable to the
  nodes of a cluster. Without it nothing changes: a credential goes only to the
  origin it was given for. Nothing else takes it: not `api` in a class, not
  `with`, not a recipe. The message of `ApiRecipes::CredentialOriginMismatch`
  names it when the credential is the one of the application.
- A `{*name}` variable spans several segments of a path, in a `base_url` and
  in the `path` of an endpoint: its value is split on `/`, each segment is
  encoded and the slashes stay. A segment that is empty, `.` or `..` raises
  `ApiRecipes::InvalidVariable`, so the value never climbs or leaves the
  path. A recipe can then let the application move its API under a prefix:
  with `base_url: '{*api_path}'` and the default `api`,
  `variables: { api_path: 'rabbitmq/api' }` in `config.values` sends
  `/rabbitmq/api/...`. In a header or a parameter `{*name}` stays text, a
  host refuses it, and `\{*name}` is text in a path and in a `base_url`.
- A portable recipe that uses `{*name}` in its `base_url` or in the `path` of
  an endpoint declares `recipe.format: 2`, so that an older version of the
  gem refuses it instead of sending `{*name}` as text. Format 1, or none,
  stays the format of every other recipe.
- `api_recipes convert` writes `\{*word}` for a `{*word}` of a 2.x description
  in the `base_url` or in the `path` of an endpoint, whether the file
  declares `word` or not, and reports it: 2.x sent it as text. In a header
  or a parameter it stays as it is.
- `api_recipes convert` makes an `<%= ... %>` tag of the `base_url` or of the
  `path` of an endpoint a `{*name}` variable, and the recipe then declares
  `recipe.format: 2`: a value of one or more segments goes where 2.x sent
  it, instead of being sent with `%2F`. A value that starts or ends with a
  slash, has two in a row or is empty, which 2.x joined, raises
  `ApiRecipes::InvalidVariable`; `convert` says so when the default written
  in the tag is one. Elsewhere a tag is still a `{name}`.
- The warning about a path parameter that looks already percent-encoded says
  that it is encoded again, and what to do: give decoded a value that your
  code encoded, and as it is a value that the API gave in this form.

## Version 3.0.0.beta5

The fifth pre-release of 3.0 describes every api with a portable recipe or
with `apis_configs`: the gem loads no other file and evaluates no ERB,
`convert` moves a whole project in one run, a `{name}` that a description
uses is a variable without a declaration, and `upgrade` makes on a terminal
the changes it is sure of.

- A `{name}` that a description uses is a variable of the API, declared or
  not. `variables` declares one only to give it a `default` or a
  `description`; one with neither has no default, and a request that needs it
  raises `ApiRecipes::MissingVariable` until a value is given. A value for a
  name that the API neither declares nor uses still raises
  `ApiRecipes::ConfigurationError`. `convert` and `import` no longer write a
  declaration with nothing in it. **A word in braces in a header, a parameter,
  the `base_url` or a path, which was text in 2.x, is now a variable that a
  request asks for, not a configuration error: `convert` keeps it text.**
- An API is described by a portable recipe, and by nothing else in a file:
  `apis_files_paths` was removed, and the gem no longer evaluates ERB.
  Assigning it raises `ApiRecipes::Error` with the command to run.
  `apis_configs` stays. `api_recipes convert` with no file moves every API
  that a file of the project describes to a recipe, in one run, and takes
  `apis_files_paths` out with the last description. `api_recipes upgrade`
  reports the option and each of those files, and on a terminal offers to
  move each API, showing the files it creates, edits and deletes.
- `api_recipes import` writes a complete portable recipe, with its `recipe`
  key and `--version`. A description that names no server gives the host as
  the variable `{host}`.
- `api_recipes upgrade` finds most of what it used to list as impossible to
  find. It reads each Ruby file as a tree: a credential assigned in the body
  of a class, through a variable, over two lines or with `send`; a credential
  that is not text; an api name that is already a method; a class with an
  address of its own and no credential; `apis_configs` assigned after the
  files; a block passed to `run` whose value is used; `request`, `to_s` and
  `respond_to?` on what `run` returned; a constant of the gem written alone in
  a class that includes `ApiRecipes`. In a description it finds an option
  that inner endpoints now find on the endpoint that contains them, and an
  endpoint with no method of its own. The list of what the command cannot
  find goes from 29 entries to 12.
- `api_recipes upgrade` offers, on a terminal, to make the changes it is sure
  of: `ApiRecipes.print_urls = ...` and the credentials assigned on
  `ApiRecipes.NAME` move into the block of `ApiRecipes.configure`. Each
  change is shown as a diff and made only after `y`, in files that git has
  committed as they are now. For a `rescue` that names no class it offers to
  put `rescue ApiRecipes::Error` with a `raise` before it, as 2.x behaved, and
  a `rescue` that already comes after one that catches the errors of the gem
  is no longer reported. It asks only when the answers come from a terminal
  and the results go to one; away from a terminal, and with `--no-code`, the
  command changes nothing. A file saved while the question waits is not
  written over.
- `api_recipes upgrade` ends with `What to do now`: the steps to take, one for
  each kind of finding that there is. What needs an answer comes last: what
  was checked and the changes the command cannot find are printed first, then
  the findings, the code to paste and the summary. On a terminal the results
  are in sections with a colour for each kind of finding, and the lines fit
  the width of the window; through a pipe and with `NO_COLOR` the text has no
  colours.
- `api_recipes import` and `api_recipes convert` take `--calls`: the recipe
  they write has, in a comment beside each endpoint, how it is called in Ruby
  (`.repos.issues(owner, repo).show(issue_number)`). The comments are made
  from the recipe just written and do not change it.
- `api_recipes routes`, and the calls that `install` and `update` list, show
  an endpoint whose name has no method of its own as it is reached:
  `github[:run]`, `github.repos["404"]`.
- `api_recipes routes` needs no file: in the root of a project it lists the
  calls of every file that describes an api and of every installed recipe.
  What an ERB tag gives is shown as the variable `{erb}`, without running the
  tag; `--erb` still evaluates the file.
- `api_recipes convert` takes `config.apis_files_paths` out of the block of
  `configure` when the command can tell that it loads no file after the
  description it moved; otherwise it says that the lines can go.
- `api_recipes install` and `update` say `(NAME and the endpoints it contains)`
  beside a header or a parameter that an endpoint adds. The documents describe
  `default_headers` and `default_params` of an endpoint as what a request finds
  when it looks up the tree.

## Version 3.0.0.beta4

The fourth pre-release of 3.0 makes the passage from 2.x automatic: `upgrade`
finds what to check by itself, `convert` moves an api of a project to a
portable recipe, and a variable can give every option of a request.

- A `{variable}` can give the `protocol`, the `port`, the `timeout`,
  `on_bad_code`, `mime_type`, the `verb` and `ok_code`. The value is looked for
  as the one of any variable when the request is built, and must be a value of
  the option: anything else raises `ApiRecipes::InvalidVariable` before the
  request is sent, and a default that is not one is a configuration error. A
  credential stays bound to the protocol, the host and the port of the level
  that gave it. `api_recipes install` warns when the protocol of a recipe is
  `http` by default or is left to the application.
- `api_recipes upgrade` needs no argument: run in the root of a project, it
  finds the Ruby files (`*.rb` and `*.rake`) and the files that describe an api,
  says what it checked, and applies the checks that also match unrelated code,
  such as a bare `rescue`, only to the files that use the gem. A declared api
  that no file describes is pointed out. With paths and `--config` it works as
  before, and a directory is searched for `*.rake` files too.
- `api_recipes convert FILE` moves an api of a project to a portable recipe. In
  the root of a project it installs the recipe, moves the code of each ERB tag
  to `config.values` in the file that calls `ApiRecipes.configure`, writes
  `verify_with` where a class declares the api, removes the old description
  and lists what it changed; with `--to DIR` it writes the recipe alone. It
  runs nothing of the file, never copies a header or a parameter named like a
  credential into the recipe, checks the result as a portable recipe, changes
  a file only when git can undo it, and changes everything or nothing. When it
  does not change the project it gives the steps to do by hand, with the code
  to paste and where.
- A file called `NAME.recipe.yml` that both `apis_files_paths` and
  `recipes_paths` name is left to `recipes_paths`, so that one pattern can
  match the old files and the recipes of one folder.
- `api_recipes upgrade` gives the code to paste where what to write is known:
  the whole block of `ApiRecipes.configure` with the values that lines of the
  application gave when it started, and the replacement under the other
  findings. `--no-code` leaves it out.
- `api_recipes upgrade` checks a configuration file that contains ERB without
  running its code: what a `<%= ... %>` tag gives is left out and counted, the
  rest is checked. `--erb` still evaluates the file. A file called
  `NAME.recipe.yml` is checked as a portable recipe.

## Version 3.0.0.beta3

The third pre-release of 3.0 adds portable recipes: recipes written by others,
which are data only, and the commands that install them.

- `config.recipes_paths` loads the installed recipes. A file there is called
  `NAME.recipe.yml`, holds one api with the key `recipe` (its `name` and
  `version`), is never evaluated with ERB and is read as plain YAML: no anchors,
  aliases, tags or merge keys, no key given twice, only visible text, comments
  included, and limits on its size. It cannot
  carry `verify_with`, cannot take the name of an api that another source
  defines, and a variable of its `host` cannot decide where the host ends.
- Every file of `recipes_paths` must match the checksum that the `recipes.lock`
  of its folder holds for it. A file changed after it was installed, or never
  installed, raises `ApiRecipes::ConfigurationError`.
- `api_recipes install NAME` reads `recipes/NAME.recipe.yml` from the
  [cookbook](https://github.com/madAle/api_recipes-cookbook), or from the Git
  repository given with `--from`, at the head or at the tag `NAME-VERSION` given
  with `--version`. It shows the address, where the credential goes, the
  headers sent with every request, the variables and every call that is not a
  GET, then asks before it writes the
  recipe and `recipes.lock` in `config/api_recipes`, or in the folder given with
  `--to`. `api_recipes install FILE` installs a file. The download is done by
  `git`, over `https` or `ssh` only, without a working copy.
- `api_recipes update NAME` replaces an installed recipe with the one its
  repository has now, after showing what changes in the address, the
  credential, the headers and the verbs.
- `api_recipes check` compares the installed recipes with `recipes.lock`;
  `api_recipes check FILE` says whether a file is a valid portable recipe.
- `api_recipes routes` also reads a portable recipe.
- A `*.recipe.yml` given to `apis_files_paths` is still refused; the message now
  says to give it to `recipes_paths`.
- A private repository of recipes works over `https` with the credentials that
  `git` already has for its host, and over `ssh` with the keys that `ssh`
  already uses: the address is `user@host:path` or `ssh://user@host/path`.
  On a terminal `git` asks for the user name and the password it does not
  have, as it does for a clone; without a terminal nothing is asked. When the
  credentials are missing or refused, when `ssh` does not know the host, has no
  key the host accepts or warns that the key of the host has changed, the
  message says so. `install` and `update` say which address they read before
  `git` connects to it.

**The credential and the variables of the whole application and of a class
are given when the application starts, and nowhere else.**
`ApiRecipes.github.authorization = ...`, `basic_auth=` and `variables=` now
raise `ApiRecipes::Error` on `ApiRecipes.github`, on a class and on a module:
what they hold is shared by every thread, and code that assigned it for each
user could send the token of one user with the request of another. Give them
to `config.values = { github: { authorization: ..., variables: { ... } } }`
inside `ApiRecipes.configure`, and to `api :github, authorization: ...` in a
class. The writers still work on an object, and `with` gives a value to one
chain. `config.values` replaces `config.variables` and is assigned inside the
block of `configure` only; a `configure` changes the descriptions and those
values in one step. A subclass no longer has a level of its own: it uses the
one of the class that declares the API. The value of a variable is a String, a
Symbol or a number, kept as text: any other object is a configuration error.

**An endpoint that does not set `timeout`, `on_bad_code` or `mime_type` now
looks for it up the tree**, as it already did for `verify_with`: in the
endpoints that contain it, from the nearest, then in the API. The first value
found is used. In the previous pre-releases and in 2.x the value came from the
API. An option is written once, at the highest place where it holds; `ok_code`
is read only on its endpoint.

It also adds ways of describing an API with less text. They are part of what a
recipe can hold:

- A `{name}` in the `path` of an endpoint is a variable of the API, as in
  `host` and `base_url`: `/accounts/{account}/orders`. Its value is encoded as
  one segment, and `.`, `..` and an empty value raise
  `ApiRecipes::InvalidVariable`. `definition` has `path_variables`.
  **A word in braces in a path was text in the previous pre-releases and in
  2.x: it is now a variable, and one that is not declared is a configuration
  error. Write `\{word}` to keep the braces as text.**
- `default_params` sends query parameters with every request, as
  `default_headers` does for headers. A value can contain variables. The
  `params:` of a request win on the same name. With `auth.type: query` the
  parameter of the credential cannot be set there. `with` takes
  `default_params` too. `definition` hides the values in `to_h` and `inspect`.
- `default_headers` and `default_params` can be written on an endpoint, on top
  of those of the API. An endpoint looks for them up the tree, one name at a
  time, as for its other options.
- The name of a header is compared as HTTP does, without its case and with
  `_` read as `-`, wherever a nearer level replaces it: an endpoint, `with` and
  the options of a class. `with(default_headers: { 'accept' => ... })` replaces
  the `Accept` of the API and no longer adds a second header. The same name
  written twice in one `default_headers` is a configuration error.
- `\{` keeps a brace as text in a `base_url` too.
- `resource: true` on an endpoint adds the endpoints `show`, `create`,
  `update`, `replace` and `delete` under it; a list adds only the ones it
  names. An endpoint written with one of those names completes the generated
  one.
- `api_recipes install` and `update` show the parameters sent with every
  request and the headers and parameters that an endpoint adds. A name or a
  value that is cut is followed by its length, and the address is shown whole.
  `update` compares headers and parameters as they are written, and shows one
  line for each that is new, changed or no longer sent, with the whole values.
- A recipe can hold at most 100,000 headers and parameters on its endpoints,
  counting for each endpoint that adds some those of the endpoints above it.

## Version 3.0.0.beta2

The second pre-release of 3.0 adds two commands. Nothing changes in the library.

- `api_recipes import FILE` writes a recipe from an OpenAPI 3.0 or 3.1
  description, YAML or JSON: the address, the variables and the kind of
  authorization, the tree of endpoints with their path parameters and expected
  statuses, and a comment beside each endpoint with the operation it comes from.
  `--name`, `--only`, `--except`, `--server` and `--output` choose the name of
  the api, the paths, the server and where the recipe goes. The description is
  one local file: no other file is read, the network is not used and nothing in
  it is run.
- `api_recipes routes FILE...` lists the calls that the recipes in a file offer,
  with the verb and the address.

## Version 3.0.0.beta1

The first pre-release of 3.0. The DSL is the same, and a YAML file that is valid
for 2.x needs no change, apart from what the configuration check now refuses.
Read [UPGRADING.md](UPGRADING.md) before you move: it lists what stops, what
changes silently and what was removed, and explains `api_recipes upgrade`, which
looks for them in your code.

#### Requirements

- Requires Ruby >= 3.3 and http.rb 6 (`>= 6.0.4, < 7`). http.rb 5 is no longer
  supported.

#### What stops at once, with a message

- The configuration is validated when `ApiRecipes.configure` ends. Unknown options,
  invalid values and unknown verbs raise `ApiRecipes::ConfigurationError`, which
  lists every problem. Keys starting with `x-` are free. A failed `configure`
  leaves the previous configuration active.
- A `base_url` with a path placeholder is a configuration error: use a variable.
- A word in braces in a value of `default_headers`, such as `{id}`, is a
  variable: one that is not declared is a configuration error.
- A credential is valid only for the origin (scheme, host, port) of the level that
  set it. A class with its own `host`, `protocol` or `port` needs its own
  credential, or the request raises `ApiRecipes::CredentialOriginMismatch`. The
  same error is raised through an api or an endpoint kept in a variable across a
  `configure` that moves the api to another origin.
- A path parameter that is `nil`, empty, `.` or `..` raises
  `ApiRecipes::InvalidPathParameter`.
- `api :open`, `api :test` and other names of existing methods raise
  `ApiNameClashError`; use `as:`. An api can be declared once in a class hierarchy.
- A credential with a line break or a control character, or one that is not a
  String, raises `ApiRecipes::InvalidCredential`.
- The `headers:` of a request must be a Hash, and a control character in a name
  or a value (a tab inside a value is allowed) raises
  `ApiRecipes::ConfigurationError`, which never shows the value.
- Empty names and names with control characters are refused for apis and
  endpoints.
- `follow` accepts only `true`, `false`, `nil` or a Hash with `strict`,
  `max_hops` and `on_redirect`.
- Files are read with `YAML.safe_load`. A missing, empty or invalid file raises
  `ApiRecipes::RecipeFileError`, which names it. A file called `*.recipe.yml` is
  refused.

#### What changes without a message

- The errors inherit from `ApiRecipes::Error < StandardError`, so a bare `rescue`
  catches them.
- Path parameters are encoded one by one: a `/` becomes `%2F`, `*name` covers
  several segments, and a value you encoded yourself is encoded twice. The gem
  logs a warning once per endpoint (`config.upgrade_warnings = false` turns it off).
- Credentials set on a class or an instance take effect.
- The default logger writes to STDERR at warn level, and `print_urls` logs the URL
  at info level instead of printing it. A debug line shows each request: verb,
  URL, status and duration.
- `run` with a block returns the `Response`.
- The message of the error of `verify_with` no longer contains the response body.
- A nested endpoint without options finds `verify_with` on the endpoint that
  contains it.
- The sources of the configuration apply in the order they are assigned.
- An endpoint named like a method of the object is no longer skipped or
  replacing it: a warning is logged and it is reached with `[]`.
- A redirect to another origin drops the credentials, the `Cookie` header and the
  credential query parameter. Cookies set during a redirect chain are not carried
  to the next hop.
- `Response#fill` calls only public writers and no longer swallows their errors.
- `Response#uri` leaves out the credential query parameter when the api declares
  `auth: { type: 'query' }`.
- `Response#request` was removed, because the request holds the credentials;
  `Response#to_s` returns the body.
- A redirect to an address that http.rb reads only with the `addressable` gem
  raises `ApiRecipes::InvalidUrl` when the gem is missing.
- `Api`, `Endpoint` and `Response` refuse serialization, JSON included. A
  definition refuses `Marshal` and YAML, and its JSON is its `to_h`.

#### Removed

- `Endpoint#route` and `Route#fill`: use `Response#fill`.
- `Endpoint#name`, `#params`, `#children`, `#api` and `Api#name`, `#configs`,
  `#base_configs`, `#object`: use `definition`.
- `ApiRecipes.print_urls`: use `config.print_urls`.
- The error classes `RouteAndResourceNamesClashError`, `MissingRouteAttribute`,
  `ProvidedObjectNotAsResponseData` and `NoConfigurationGivenForEndpoint`, which
  nothing raised.
- `RouteNameClashWithExistentMethod`, `ApiRecipes::Route`, `ApiRecipes::Settings`,
  `Configuration#setup` and the internal methods of the 2.x core.
- The methods the gem added to `Hash` and `Array`, and the patch of `URI`.

#### New

- Every endpoint is reachable with `[]`: `ApiRecipes.github[:users][:show, 'octocat']`.
- `with` on an api and on an endpoint: options for one chain or one request.
- Credentials and variables are looked up along a chain: `with`, the object, the
  class and its ancestors, the global api. Assigning `nil` means "no credential".
- The `auth` option (`none`, `bearer`, `basic`, `header`, `query`) and the
  `variables` option, with `config.variables`. A class can use the variables of
  the api in its own options, and for an api that only the class declares the
  names given in `variables:` are its variables.
- `ok_code` accepts a list of statuses. `Response#success?`.
- `definition` and `definition.routes` on apis and endpoints, and a safe `inspect`,
  also on the configuration.
- `config.upgrade_warnings`, `LOG_LEVEL` in any letter case, `log_to` and
  `log_level` for the default logger.
- The `api_recipes` command with `upgrade`, and the guide UPGRADING.md.
- The examples of README.md and UPGRADING.md are checked by `spec/docs`; every
  protection of the Security section has an example in `spec/security`.

## Version 2.10.4

- Declares `logger` as a dependency: from Ruby 4.0 it is no longer a default gem.
- Adds `ApiRecipes.reset!`, which clears the global configuration and the apis defined
  on the module. It is meant for test suites.
- Adds changelog and source code links to the gem metadata.
- The README is now a complete usage guide.

## Version 2.10.3 - uri 1.x and Ruby 3.4

- `Hash#transform_keys` and `#transform_keys!` are no longer redefined: Ruby's own are
  used. The replacements broke Hash subclasses whose constructor needs arguments (e.g.
  `Dotenv::Environment` in dotenv 3) and the hash argument added in Ruby 3.0.
- Works with the uri gem 1.x: the patch that lets hostnames contain underscores is
  applied only to the RFC 2396 parser of uri < 1.0, since the RFC 3986 parser of
  uri 1.x accepts them already. Requiring api_recipes with uri 1.x raised
  `ArgumentError`.
- Allows http up to 5.x (was `<= 5.1`). http 5.1.0 requires base64 without declaring
  it, so api_recipes failed to load on Ruby 3.4.

## Version 2.10.2

- The default message of `ResponseCodeNotAsExpected` no longer includes the response
  body.

## Version 2.10.1

**SYNTAX COMPLETELY CHANGED**

#### A lot of new stuff

## Version 2.10.0

- Adds the `apis_files_paths` configuration option: api configurations can be loaded
  from YAML files.

## Version 2.9.0

- Requires Ruby >= 2.7.0. Upgrades dependencies.

## Version 2.8.1

- Fixes the deep merge of global configurations.

## Version 2.8.0

- `ResponseCodeNotAsExpected` gives access to the response object.

## Version 2.7.1

- More robust handling of port and protocol settings.

## Version 2.7.0

- Adds the `verify_with` option.

## Version 2.6.2

- Builds urls with `URI::Generic.build2`.

## Version 2.6.1

- Escapes the url path.

## Version 0.6.0 - Default to HTTPS

**POSSIBLE BREAKING CHANGES**

Requests now default to HTTPS. If you still want to use (unsecure) HTTP you have to specify it in your configs through the dedicated `protocol` option e.g.

```yaml
github:
  protocol: http
  host: api.github.com
```

## Version 0.5.0 - Better Exceptions

Exceptions now include attributes that can be accessed during the `rescue` phase in order to execute specific actions

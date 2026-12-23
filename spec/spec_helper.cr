# Altair — the batteries-included web framework for Crystal.
#
# Shared setup for the framework's test suite. The suite pins the active
# environment to `Test` and defines `SpecApp`, the single application used
# across all specs — mirroring how a real Altair project defines its one and
# only application subclass.
require "spec"
require "http/client"
require "../src/altair"

Altair.env = Altair::Env::Test

# Global-state isolation between examples. Framework registries are
# process-global — instrumentation hooks, the admission gate, the N+1
# detector and `Jobs::Queue.test_mode` — so the suite clears them before
# every example and re-arms environment-owned hooks from the current app
# configuration through the same path `RequestHandler` uses. This keeps
# examples independent of file order. Suites that deliberately build
# cross-example state opt out explicitly with:
#
# ```
# around_each do |example|
#   SpecState.without_reset { example.run }
# end
# ```
module SpecState
  class_property? skip_reset : Bool = false

  # Runs `block` without the central reset; used by the `around_each`
  # opt-out above.
  def self.without_reset(&block : -> U) : U forall U
    previous = skip_reset?
    self.skip_reset = true
    begin
      block.call
    ensure
      self.skip_reset = previous
    end
  end

  # Clears the global registries and re-arms environment-owned state unless
  # the current example opted out.
  def self.reset! : Nil
    return if skip_reset?
    Altair::Record.clear_handlers!
    Altair::Jobs::Queue.test_mode = false
    Altair::Jobs::Queue.clear_enqueued!
    if app = Altair.application_instance
      Altair::Core::RequestHandler.arm_record_hooks(app)
    end
    nil
  end
end

Spec.before_each do
  SpecState.reset!
end

class SpecApp < Altair::Application
  config.name = "SpecApp"
  config.db_url = "sqlite3://./spec/record/test.db"
  config.db_max_pool_size = 1
end

# Compile-time stubs for the routing DSL specs. The DSL wires routes to
# controller classes (`posts#show` dispatches
# `PostsController.new(request, response).show`); the specs only inspect
# route registration and the generated helpers, so the actions are defined
# but never invoked. Real controller dispatch is covered by the controller
# specs.
abstract class StubController < Altair::Controller
  def index : Nil
  end

  def show : Nil
  end

  def new : Nil
  end

  def create : Nil
  end

  def edit : Nil
  end

  def update : Nil
  end

  def destroy : Nil
  end

  def hello : Nil
  end

  def about : Nil
  end

  def dashboard : Nil
  end

  def preview : Nil
  end

  def publish : Nil
  end

  def export : Nil
  end

  def share : Nil
  end

  def review : Nil
  end

  def digest : Nil
  end
end

class PagesController < StubController
end

class RegistryController < StubController
end

class PostsController < StubController
end

class ArticlesController < StubController
end

class CommentsController < StubController
end

class PeopleController < StubController
end

class ChaptersController < StubController
end

class FilesController < StubController
end

class StatsController < StubController
end

class AddressesController < StubController
end

class NotesController < StubController
end

class AccountsController < StubController
end

class AvatarsController < StubController
end

class SettingsController < StubController
end

class UsersController < StubController
end

module Admin
  class PostsController < StubController
  end

  class StatsController < StubController
  end

  class ChaptersController < StubController
  end

  class NotesController < StubController
  end

  class ProfilesController < StubController
  end

  class SettingsController < StubController
  end
end

module Api
  module V1
    class UsersController < StubController
    end
  end
end

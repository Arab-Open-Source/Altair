# Altair — the batteries-included web framework for Crystal.
#
# This file defines the auth generator: `altair generate auth [User]` writes
# a complete registration/login stack for the given user model — model +
# migration + unique-email index, sessions and registrations controllers
# with their views, and the login/register/logout routes. Passwords are
# hashed through `Altair::Auth::PasswordHasher` via the model's
# `password_auth` declaration; sessions reuse the framework's signed-cookie
# session and the controllers' built-in auth helpers.
module Altair
  module CLI
    module Generators
      class Auth
        include Base

        # The user model name argument, e.g. `User`.
        getter name : String

        def initialize(@name : String = "User")
        end

        # The model's class name, e.g. `User`.
        def class_name : String
          classify(@name)
        end

        # The backing table name, e.g. `users`.
        def table : String
          tableize(class_name)
        end

        # Writes the model, migration, controllers, views, schema seed and
        # routes. Returns every written path.
        def generate : Array(Path)
          paths = [] of Path
          paths << write_model
          paths << write_migration
          if csrf = ensure_csrf_protection
            paths << csrf
          end
          if mail = ensure_mail_configuration
            paths << mail
          end
          paths << write_sessions_controller
          paths << write_registrations_controller
          paths << write_passwords_controller
          paths << write_view("sessions", "new", session_new_view)
          paths << write_view("registrations", "new", registration_new_view)
          paths << write_view("passwords", "new", password_new_view)
          paths << write_view("passwords", "sent", password_sent_view)
          paths << write_view("passwords", "edit", password_edit_view)
          paths << Base.seed_schema(table, user_columns)
          paths << register_routes
          paths
        end

        # Makes the generated auth forms safe for projects created before
        # ApplicationController enabled forgery protection.
        private def ensure_csrf_protection : Path?
          path = Path.new("src/app/controllers/application_controller.cr")
          return unless File.exists?(path)
          content = File.read(path)
          return path if content.includes?("protect_from_forgery")
          index = content.rindex("end")
          return path unless index
          content = content.insert(index, "  protect_from_forgery\n")
          File.write(path, content)
          Base.announce(path)
        end

        # Adds the mail configuration used by the password-reset controller
        # to projects generated before mail support existed.
        private def ensure_mail_configuration : Path?
          path = Path.new("src/config/application.cr")
          return unless File.exists?(path)
          content = File.read(path)
          return path if content.includes?("Altair::Mail.configure")
          content = content.rstrip + "\n\n" + mail_configuration + "\n"
          File.write(path, content)
          Base.announce(path)
        end

        private def mail_configuration : String
          String.build do |io|
            io << "Altair::Mail.configure do |mail|\n"
            io << "  mail.from = ENV[\"MAIL_FROM\"]? || \"no-reply@example.com\"\n"
            io << "  if Altair.env.production?\n"
            io << "    tls = case ENV[\"SMTP_TLS\"]?.try(&.downcase)\n"
            io << "          when \"starttls\" then :starttls\n"
            io << "          when \"implicit\", \"ssl\" then :implicit\n"
            io << "          else :none\n"
            io << "          end\n"
            io << "    mail.adapter = Altair::Mail::SMTPAdapter.new(\n"
            io << "      ENV[\"SMTP_HOST\"]? || \"localhost\",\n"
            io << "      port: (ENV[\"SMTP_PORT\"]? || \"25\").to_i,\n"
            io << "      username: ENV[\"SMTP_USERNAME\"]?,\n"
            io << "      password: ENV[\"SMTP_PASSWORD\"]?,\n"
            io << "      tls: tls\n"
            io << "    )\n"
            io << "  else\n"
            io << "    mail.adapter = Altair::Mail::FileAdapter.new(Path[\"./tmp/mail\"])\n"
            io << "  end\n"
            io << "end\n"
          end
        end

        private def write_model : Path
          content = String.build do |io|
            io << "# #{class_name} persisted through Altair::Record with password authentication.\n"
            io << "class #{class_name} < Altair::Record::Model\n"
            io << "  table :#{table}\n"
            io << "\n"
            io << "  validates_presence_of :email\n"
            io << "  validates_uniqueness_of :email\n"
            io << "  validates_format_of :email,\n"
            io << "    with: /\\A[^@\\s]+@[^@\\s]+\\.[^@\\s]+\\z/\n"
            io << "\n"
            io << "  password_auth min_length: 8\n"
            io << "\n"
            io << "  def issue_password_reset : String\n"
            io << "    token, digest = Altair::Auth::PasswordReset.generate\n"
            io << "    self.reset_password_token = digest\n"
            io << "    self.reset_password_sent_at = Time.utc\n"
            io << "    save!\n"
            io << "    token\n"
            io << "  end\n"
            io << "\n"
            io << "  def password_reset_token_valid?(token : String) : Bool\n"
            io << "    Altair::Auth::PasswordReset.valid?(reset_password_token, reset_password_sent_at, token)\n"
            io << "  end\n"
            io << "\n"
            io << "  def clear_password_reset : Nil\n"
            io << "    self.reset_password_token = nil\n"
            io << "    self.reset_password_sent_at = nil\n"
            io << "    save!\n"
            io << "  end\n"
            io << "end\n"
          end
          write_file(Path.new("src/app/models/#{Inflector.underscore(class_name)}.cr"), content)
        end

        private def user_columns : Array(Column)
          [
            Column.new("id", :integer),
            Column.new("email", :string),
            Column.new("password_digest", :string),
            Column.new("reset_password_token", :string),
            Column.new("reset_password_sent_at", :datetime),
            Column.new("created_at", :datetime),
            Column.new("updated_at", :datetime),
          ]
        end

        private def write_migration : Path
          migration = Migration.new("Create#{Inflector.pluralize(class_name)}",
            [Column.new("email", :string), Column.new("password_digest", :string),
             Column.new("reset_password_token", :string), Column.new("reset_password_sent_at", :datetime)])
          if migration.exists?
            return migration.path
          end
          path = migration.generate
          append_unique_index(path)
          path
        end

        # Adds the unique email index to the generated migration, after its
        # create_table call.
        private def append_unique_index(path : Path) : Nil
          lines = File.read_lines(path.to_s)
          insert_at = (lines.index(&.includes?("def up")).try(&.+(1))) || lines.size
          indent = "    "
          lines.insert(insert_at, "#{indent}schema.add_index(:#{table}, :email, unique: true)")
          File.write(path, lines.join('\n'))
        end

        private def write_sessions_controller : Path
          content = String.build do |io|
            io << "# SessionsController — password login and logout.\n"
            io << "class SessionsController < ApplicationController\n"
            io << "  templates \"sessions\",\n"
            io << "    root: __DIR__ + \"/../views\",\n"
            io << "    layout: \"application\",\n"
            io << "    new: {} of String => String\n"
            io << "\n"
            io << "  def new : Nil\n"
            io << "    render :new\n"
            io << "  end\n"
            io << "\n"
            io << "  def create : Nil\n"
            io << "    email = params[\"email\"]?.to_s.strip.downcase\n"
            io << "    password = params[\"password\"]?.to_s\n"
            io << "    if (user = find_user(email)) && user.authenticate_password(password)\n"
            io << "      if user.password_digest_stale?\n"
            io << "        user.password = password\n"
            io << "        user.save\n"
            io << "      end\n"
            io << "      sign_in(user.id.not_nil!.to_s)\n"
            io << "      redirect_to \"/\"\n"
            io << "    else\n"
            io << "      render html: login_failed_html(email), status: ::HTTP::Status::UNPROCESSABLE_ENTITY\n"
            io << "    end\n"
            io << "  end\n"
            io << "\n"
            io << "  def destroy : Nil\n"
            io << "    sign_out\n"
            io << "    redirect_to \"/login\"\n"
            io << "  end\n"
            io << "\n"
            io << "  private def find_user(email : String) : #{class_name}?\n"
            io << "    #{class_name}.find_by_email(email)\n"
            io << "  end\n"
            io << "\n"
            io << "  private def login_failed_html(email : String) : String\n"
            io << "    String.build do |html|\n"
            io << "      html << \"<h1>Sign in</h1>\"\n"
            io << "      html << \"<p class=\\\"error\\\">Invalid email or password.</p>\"\n"
            io << "      html << \"<form action=\\\"/login\\\" method=\\\"post\\\">\"\n"
            io << "      html << \"<input type=\\\"hidden\\\" name=\\\"_csrf\\\" value=\\\"\" << form_authenticity_token << \"\\\">\"\n"
            io << "      html << \"<label>Email <input type=\\\"email\\\" name=\\\"email\\\" value=\\\"\" << email << \"\\\"></label>\"\n"
            io << "      html << \"<label>Password <input type=\\\"password\\\" name=\\\"password\\\"></label>\"\n"
            io << "      html << \"<button type=\\\"submit\\\">Sign in</button></form>\"\n"
            io << "    end\n"
            io << "  end\n"
            io << "end\n"
          end
          write_file(Path.new("src/app/controllers/sessions_controller.cr"), content)
        end

        private def write_registrations_controller : Path
          underscored = Inflector.underscore(class_name)
          content = String.build do |io|
            io << "# RegistrationsController — account creation with password confirmation.\n"
            io << "class RegistrationsController < ApplicationController\n"
            io << "  templates \"registrations\",\n"
            io << "    root: __DIR__ + \"/../views\",\n"
            io << "    layout: \"application\",\n"
            io << "    new: {#{underscored}: #{class_name}}\n"
            io << "\n"
            io << "  def new : Nil\n"
            io << "    render :new, locals: {#{underscored}: #{class_name}.new}\n"
            io << "  end\n"
            io << "\n"
            io << "  def create : Nil\n"
            io << "    user = #{class_name}.new(\n"
            io << "      email: params[\"email\"]?.to_s.strip.downcase,\n"
            io << "    )\n"
            io << "    user.password = params[\"password\"]?\n"
            io << "    user.password_confirmation = params[\"password_confirmation\"]?\n"
            io << "    if user.save\n"
            io << "      sign_in(user.id.not_nil!.to_s)\n"
            io << "      redirect_to \"/\"\n"
            io << "    else\n"
            io << "      response.status = ::HTTP::Status::UNPROCESSABLE_ENTITY\n"
            io << "      render :new, locals: {#{underscored}: user}\n"
            io << "    end\n"
            io << "  end\n"
            io << "end\n"
          end
          write_file(Path.new("src/app/controllers/registrations_controller.cr"), content)
        end

        private def write_view(dir : String, file : String, content : String) : Path
          write_file(Path.new("src/app/views/#{dir}/#{file}.ecr"), content)
        end

        private def write_passwords_controller : Path
          content = String.build do |io|
            io << "# PasswordsController — request and complete a password reset.\n"
            io << "require \"uri\"\n"
            io << "\n"
            io << "class PasswordsController < ApplicationController\n"
            io << "  templates \"passwords\",\n"
            io << "    root: __DIR__ + \"/../views\",\n"
            io << "    layout: \"application\",\n"
            io << "    new: {} of String => String,\n"
            io << "    sent: {} of String => String,\n"
            io << "    edit: {token: String}\n"
            io << "\n"
            io << "  def new : Nil\n"
            io << "    render :new\n"
            io << "  end\n"
            io << "\n"
            io << "  def create : Nil\n"
            io << "    email = params[\"email\"]?.to_s.strip.downcase\n"
            io << "    if !email.empty? && (user = #{class_name}.find_by_email(email))\n"
            io << "      send_reset_email(user, user.issue_password_reset)\n"
            io << "    end\n"
            io << "    render :sent\n"
            io << "  end\n"
            io << "\n"
            io << "  def edit : Nil\n"
            io << "    token = params[\"token\"]?.to_s\n"
            io << "    if find_user(token)\n"
            io << "      render :edit, locals: {token: token}\n"
            io << "    else\n"
            io << "      render html: \"Invalid or expired password reset link.\", status: ::HTTP::Status::UNPROCESSABLE_ENTITY\n"
            io << "    end\n"
            io << "  end\n"
            io << "\n"
            io << "  def update : Nil\n"
            io << "    token = params[\"token\"]?.to_s\n"
            io << "    user = find_user(token)\n"
            io << "    unless user\n"
            io << "      render html: \"Invalid or expired password reset link.\", status: ::HTTP::Status::UNPROCESSABLE_ENTITY\n"
            io << "      return\n"
            io << "    end\n"
            io << "    user.password = params[\"password\"]?\n"
            io << "    user.password_confirmation = params[\"password_confirmation\"]?\n"
            io << "    if user.save\n"
            io << "      user.clear_password_reset\n"
            io << "      flash[\"notice\"] = \"Password updated. Please sign in.\"\n"
            io << "      redirect_to \"/login\"\n"
            io << "    else\n"
            io << "      response.status = ::HTTP::Status::UNPROCESSABLE_ENTITY\n"
            io << "      render :edit, locals: {token: token}\n"
            io << "    end\n"
            io << "  end\n"
            io << "\n"
            io << "  private def find_user(token : String) : #{class_name}?\n"
            io << "    return nil if token.empty?\n"
            io << "    user = #{class_name}.find_by_reset_password_token(Altair::Auth::PasswordReset.digest(token))\n"
            io << "    user && user.password_reset_token_valid?(token) ? user : nil\n"
            io << "  end\n"
            io << "\n"
            io << "  private def send_reset_email(user : #{class_name}, token : String) : Nil\n"
            io << "    email = user.email\n"
            io << "    return unless email\n"
            io << "    link = \"/password/edit?token=\#{URI.encode_www_form(token)}\"\n"
            io << "    Altair::Mail.deliver(Altair::Mail::Message.new(\n"
            io << "      to: [email],\n"
            io << "      subject: \"Reset your password\",\n"
            io << "      text: \"Use this link to reset your password:\\n\\n\#{link}\\n\\nIf you did not request this, ignore this message.\"\n"
            io << "    ))\n"
            io << "  end\n"
            io << "end\n"
          end
          write_file(Path.new("src/app/controllers/passwords_controller.cr"), content)
        end

        private def password_new_view : String
          String.build do |io|
            io << "<h1>Reset your password</h1>\n"
            io << "<form action=\"/password\" method=\"post\">\n"
            io << "  <input type=\"hidden\" name=\"_csrf\" value=\"<%= form_authenticity_token %>\">\n"
            io << "  <label>Email <input type=\"email\" name=\"email\" required></label>\n"
            io << "  <button type=\"submit\">Send reset link</button>\n"
            io << "</form>\n"
            io << "<p><a href=\"/login\">Back to sign in</a></p>\n"
          end
        end

        private def password_sent_view : String
          String.build do |io|
            io << "<h1>Check your email</h1>\n"
            io << "<p>If an account exists for that address, a reset link has been sent.</p>\n"
            io << "<p><a href=\"/login\">Back to sign in</a></p>\n"
          end
        end

        private def password_edit_view : String
          String.build do |io|
            io << "<h1>Choose a new password</h1>\n"
            io << "<form action=\"/password\" method=\"post\">\n"
            io << "  <input type=\"hidden\" name=\"_method\" value=\"patch\">\n"
            io << "  <input type=\"hidden\" name=\"_csrf\" value=\"<%= form_authenticity_token %>\">\n"
            io << "  <input type=\"hidden\" name=\"token\" value=\"<%= token %>\">\n"
            io << "  <label>New password <input type=\"password\" name=\"password\" required></label>\n"
            io << "  <label>Confirm password <input type=\"password\" name=\"password_confirmation\" required></label>\n"
            io << "  <button type=\"submit\">Update password</button>\n"
            io << "</form>\n"
          end
        end

        private def session_new_view : String
          String.build do |io|
            io << "<h1>Sign in</h1>\n"
            io << "<form action=\"/login\" method=\"post\">\n"
            io << "  <input type=\"hidden\" name=\"_csrf\" value=\"<%= form_authenticity_token %>\">\n"
            io << "  <label>Email <input type=\"email\" name=\"email\" required></label>\n"
            io << "  <label>Password <input type=\"password\" name=\"password\" required></label>\n"
            io << "  <button type=\"submit\">Sign in</button>\n"
            io << "</form>\n"
            io << "<p><a href=\"/register\">Create an account</a></p>\n"
            io << "<p><a href=\"/password/new\">Forgot password?</a></p>\n"
          end
        end

        private def registration_new_view : String
          underscored = Inflector.underscore(class_name)
          String.build do |io|
            io << "<h1>Create an account</h1>\n"
            io << "<% unless #{underscored}.errors.empty? %>\n"
            io << "  <% #{underscored}.errors.full_messages.each do |message| %>\n"
            io << "    <p class=\"error\"><%= message %></p>\n"
            io << "  <% end %>\n"
            io << "<% end %>\n"
            io << "<form action=\"/register\" method=\"post\">\n"
            io << "  <input type=\"hidden\" name=\"_csrf\" value=\"<%= form_authenticity_token %>\">\n"
            io << "  <label>Email <input type=\"email\" name=\"email\" value=\"<%= #{underscored}.email %>\"></label>\n"
            io << "  <label>Password <input type=\"password\" name=\"password\"></label>\n"
            io << "  <label>Confirm password <input type=\"password\" name=\"password_confirmation\"></label>\n"
            io << "  <button type=\"submit\">Register</button>\n"
            io << "</form>\n"
            io << "<p><a href=\"/login\">Sign in instead</a></p>\n"
          end
        end

        private def register_routes : Path
          Base.register_route_lines([
            %(get "/register", to: "registrations#new"),
            %(post "/register", to: "registrations#create"),
            %(get "/login", to: "sessions#new"),
            %(post "/login", to: "sessions#create"),
            %(delete "/logout", to: "sessions#destroy"),
            %(get "/password/new", to: "passwords#new"),
            %(post "/password", to: "passwords#create"),
            %(get "/password/edit", to: "passwords#edit"),
            %(patch "/password", to: "passwords#update"),
          ])
        end
      end
    end
  end
end

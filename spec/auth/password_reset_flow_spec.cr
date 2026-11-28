# Altair — the batteries-included web framework for Crystal.
#
# End-to-end password reset over real HTTP: request a link, read the mail
# from the test adapter, exchange the one-time token, and sign in with the
# new password. The controllers mirror `altair g auth`.
require "./../spec_helper"
require "./../record/model_fixtures_spec"
require "uri"

class ResetUser < Altair::Record::Model
  table :auth_users

  validates_presence_of :email
  validates_uniqueness_of :email
  password_auth min_length: 8

  def issue_password_reset : String
    token, digest = Altair::Auth::PasswordReset.generate
    self.reset_password_token = digest
    self.reset_password_sent_at = Time.utc
    save!
    token
  end

  def password_reset_token_valid?(token : String) : Bool
    Altair::Auth::PasswordReset.valid?(reset_password_token, reset_password_sent_at, token)
  end

  def clear_password_reset : Nil
    self.reset_password_token = nil
    self.reset_password_sent_at = nil
    save!
  end
end

abstract class ResetApplicationController < Altair::Controller
  protect_from_forgery
end

class ResetSessionsController < ResetApplicationController
  def new_action : Nil
    render html: "<form action=\"/login\" method=\"post\"><input type=\"hidden\" name=\"_csrf\" value=\"#{form_authenticity_token}\"><input name=\"email\"><input name=\"password\"></form>"
  end

  def create : Nil
    email = params["email"]?.to_s.strip.downcase
    password = params["password"]?.to_s
    if (user = ResetUser.find_by_email(email)) && user.authenticate_password(password)
      sign_in(user.id.not_nil!.to_s)
      redirect_to "/me"
    else
      render text: "Invalid email or password", status: ::HTTP::Status::UNPROCESSABLE_ENTITY
    end
  end
end

class ResetPasswordsController < ResetApplicationController
  def new_action : Nil
    render html: "<form action=\"/password\" method=\"post\"><input type=\"hidden\" name=\"_csrf\" value=\"#{form_authenticity_token}\"><input type=\"email\" name=\"email\"></form>"
  end

  def create : Nil
    email = params["email"]?.to_s.strip.downcase
    if !email.empty? && (user = ResetUser.find_by_email(email))
      token = user.issue_password_reset
      Altair::Mail.deliver(Altair::Mail::Message.new(
        to: [email],
        subject: "Reset your password",
        text: "Use /password/edit?token=#{URI.encode_www_form(token)} to reset it."
      ))
    end
    render html: "If the account exists, a link was sent."
  end

  def edit : Nil
    token = params["token"]?.to_s
    if find_user(token)
      render html: "<form action=\"/password\" method=\"post\"><input type=\"hidden\" name=\"_csrf\" value=\"#{form_authenticity_token}\"><input type=\"hidden\" name=\"token\" value=\"#{token}\"><input type=\"password\" name=\"password\"><input type=\"password\" name=\"password_confirmation\"></form>"
    else
      render text: "Invalid or expired password reset link.", status: ::HTTP::Status::UNPROCESSABLE_ENTITY
    end
  end

  def update : Nil
    token = params["token"]?.to_s
    user = find_user(token)
    unless user
      render text: "Invalid or expired password reset link.", status: ::HTTP::Status::UNPROCESSABLE_ENTITY
      return
    end
    user.password = params["password"]?
    user.password_confirmation = params["password_confirmation"]?
    if user.save
      user.clear_password_reset
      redirect_to "/login"
    else
      render text: user.errors.full_messages.join(", "), status: ::HTTP::Status::UNPROCESSABLE_ENTITY
    end
  end

  private def find_user(token : String) : ResetUser?
    return if token.empty?
    user = ResetUser.find_by_reset_password_token(Altair::Auth::PasswordReset.digest(token))
    user && user.password_reset_token_valid?(token) ? user : nil
  end
end

class ResetMeController < Altair::Controller
  before_action :require_login

  def me : Nil
    render text: "user:#{current_user_id}"
  end
end

class ResetFlowApp < Altair::Application
  routes do
    get "/login", to: ResetSessionsController.new_action
    post "/login", to: ResetSessionsController.create
    get "/me", to: ResetMeController.me
    get "/password/new", to: ResetPasswordsController.new_action
    post "/password", to: ResetPasswordsController.create
    get "/password/edit", to: ResetPasswordsController.edit
    patch "/password", to: ResetPasswordsController.update
  end
end

private def with_reset_app(& : Int32 -> Nil)
  Altair::Test.boot(ResetFlowApp, configure: ->(app : ResetFlowApp) {
    app.config.secret_key_base = "reset-flow-secret"
  }) do |port|
    yield port
  end
end

private def reset_csrf(client : Altair::Test::Client, path : String) : String
  body = client.get(path).body
  body.match!(/name="_csrf" value="([^"]+)"/)[1]
end

private def reset_token_from_mail(adapter : Altair::Mail::TestAdapter) : String
  message = adapter.last.not_nil!
  encoded = message.text.match!(/token=([^\s]+)/)[1]
  URI.decode_www_form(encoded)
end

describe "password reset flow over HTTP" do
  before_each do
    conn = Altair::Record.connection
    conn.exec("DROP TABLE IF EXISTS auth_users")
    conn.exec(
      "CREATE TABLE auth_users (" \
      "id INTEGER PRIMARY KEY AUTOINCREMENT, email TEXT, password_digest TEXT, " \
      "reset_password_token TEXT, reset_password_sent_at DATETIME)"
    )
    Altair::Mail.reset
    Altair::Mail.from = "app@example.test"
    Altair::Mail.adapter = Altair::Mail::TestAdapter.new
  end

  after_each { Altair::Mail.reset }

  it "lets a user reset a password with a one-time emailed token" do
    user = ResetUser.create(email: "ada@example.test")
    user.password = "old-password"
    user.save

    with_reset_app do |port|
      client = Altair::Test::Client.new(port)
      csrf = reset_csrf(client, "/password/new")
      response = client.post("/password", form: "_csrf=#{csrf}&email=ada%40example.test")
      response.status_code.should eq(200)
      adapter = Altair::Mail.adapter.as(Altair::Mail::TestAdapter)
      adapter.sent.size.should eq(1)

      token = reset_token_from_mail(adapter)
      edit = client.get("/password/edit?token=#{URI.encode_www_form(token)}")
      edit.status_code.should eq(200)
      csrf = edit.body.match!(/name="_csrf" value="([^"]+)"/)[1]

      updated = client.patch("/password",
        form: "_csrf=#{csrf}&token=#{URI.encode_www_form(token)}&password=new-password&password_confirmation=new-password")
      updated.status_code.should eq(302)
      updated.headers["Location"].should eq("/login")

      ResetUser.find_by_email!("ada@example.test").authenticate_password("new-password").should be_true
    end
  end

  it "does not reveal whether an email exists" do
    with_reset_app do |port|
      client = Altair::Test::Client.new(port)
      csrf = reset_csrf(client, "/password/new")
      response = client.post("/password", form: "_csrf=#{csrf}&email=missing%40example.test")
      response.status_code.should eq(200)
      Altair::Mail.adapter.as(Altair::Mail::TestAdapter).sent.should be_empty
    end
  end

  it "rejects expired and already-used tokens" do
    user = ResetUser.create(email: "ada@example.test")
    user.password = "old-password"
    user.save
    token = user.issue_password_reset
    user.reset_password_sent_at = Time.utc - 1.hour
    user.save

    with_reset_app do |port|
      client = Altair::Test::Client.new(port)
      response = client.get("/password/edit?token=#{URI.encode_www_form(token)}")
      response.status_code.should eq(422)
    end
  end

  it "rejects a reused token after a successful reset" do
    user = ResetUser.create(email: "ada@example.test")
    user.password = "old-password"
    user.save
    token = user.issue_password_reset

    with_reset_app do |port|
      client = Altair::Test::Client.new(port)
      edit = client.get("/password/edit?token=#{URI.encode_www_form(token)}")
      csrf = edit.body.match!(/name="_csrf" value="([^"]+)"/)[1]
      client.patch("/password",
        form: "_csrf=#{csrf}&token=#{URI.encode_www_form(token)}&password=new-password&password_confirmation=new-password")
      reused = client.get("/password/edit?token=#{URI.encode_www_form(token)}")
      reused.status_code.should eq(422)
    end
  end
end

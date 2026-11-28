require "socket"

# A one-shot plain SMTP server used by the adapter specs.
class FakeSMTPServer
  getter port : Int32
  getter commands : Array(String) = [] of String
  getter data : Array(String) = [] of String

  def initialize(@greeting : Int32 = 220, @ehlo_code : Int32 = 250,
                 @auth_code : Int32 = 235, @mail_code : Int32 = 250,
                 @advertise_auth : Bool = true, @advertise_starttls : Bool = false)
    @server = TCPServer.new("127.0.0.1", 0)
    @port = @server.local_address.port
    @done = Channel(Nil).new(1)
    @in_data = false
    spawn { accept_once }
  end

  # Waits until the server has handled its single connection.
  def wait : Nil
    @done.receive
  end

  # Stops listening.
  def close : Nil
    @server.close
  rescue IO::Error
    nil
  end

  private def accept_once : Nil
    if socket = @server.accept?
      handle(socket)
    end
    @done.send(nil)
  end

  private def handle(socket : TCPSocket) : Nil
    socket.read_timeout = 5.seconds
    socket << "#{@greeting} fake ESMTP\r\n"
    while raw = socket.gets('\n', chomp: false)
      line = raw.chomp
      @commands << line
      if @in_data
        if line == "."
          @in_data = false
          socket << "250 queued\r\n"
        else
          @data << line
        end
        next
      end
      reply(socket, line)
      break if line == "QUIT"
    end
    socket.close
  end

  private def reply(socket : TCPSocket, line : String) : Nil
    if line.starts_with?("EHLO")
      if @ehlo_code == 250
        socket << "250-fake\r\n"
        socket << "250-AUTH PLAIN\r\n" if @advertise_auth
        socket << "250-STARTTLS\r\n" if @advertise_starttls
        socket << "250 HELP\r\n"
      else
        socket << "#{@ehlo_code} ESMTP unavailable\r\n"
      end
    elsif line.starts_with?("HELO")
      socket << "250 fake\r\n"
    elsif line.starts_with?("AUTH PLAIN")
      socket << "#{@auth_code} auth result\r\n"
    elsif line.starts_with?("MAIL FROM")
      socket << "#{@mail_code} sender\r\n"
    elsif line.starts_with?("RCPT TO")
      socket << "250 recipient\r\n"
    elsif line == "DATA"
      @in_data = true
      socket << "354 go ahead\r\n"
    elsif line == "QUIT"
      socket << "221 bye\r\n"
    else
      socket << "500 unknown\r\n"
    end
  end
end

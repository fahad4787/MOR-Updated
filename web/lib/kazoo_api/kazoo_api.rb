require 'net/http'
require 'uri'
require 'json'

module KazooAPI
  class Client

    def initialize(server, account_id = '', user_id = '')
      @error = []
      @account_name = server.pbx_account_name
      @url = "#{server.server_ip}:8000/v2/"
      response = auth_token(Digest::MD5.hexdigest("#{server.pbx_username}:#{server.pbx_secret}").to_s)
      @auth_token = response['auth_token']
      @account_id = (account_id == '') ? response['data']['account_id'].to_s : account_id.to_s
      @user_id = user_id
    end

    def add_number(number)
      make_request('put', {}, "accounts/#{@account_id}/phone_numbers/#{number}")
    end

    def add_numbers(numbers)
      make_request('put', { numbers: numbers }, "accounts/#{@account_id}/phone_numbers/collection")
    end

    def delete_number(number)
      make_request('delete', {}, "accounts/#{@account_id}/phone_numbers/#{number}")
    end

    def delete_numbers(numbers)
      make_request('delete', { numbers: numbers }, "accounts/#{@account_id}/phone_numbers/collection?hard=true")
    end

    def get_carriers
      make_request('get', {}, "accounts/#{@account_id}/resources")
    end

    def get_carrier(carrier_id)
      make_request('get', {}, "accounts/#{@account_id}/resources/#{carrier_id}")
    end

    def create_carrier(data)
      make_request('put', data, "accounts/#{@account_id}/resources")
    end

    def change_carrier(carrier_id, data = {})
      make_request('post', data, "accounts/#{@account_id}/resources/#{carrier_id}")
    end

    def delete_carrier(carrier_id)
      make_request('delete', {}, "accounts/#{@account_id}/resources/#{carrier_id}")
    end

    def get_users
      make_request('get', {}, "accounts/#{@account_id}/users")
    end

    def get_first_user_id
      get_users['data'][0]['id']
    end

    def update_user(data = {})
      make_request('patch', data, "accounts/#{@account_id}/users/#{@user_id}")
    end

    def error
      @error
    end

    def user_id
      @user_id
    end

    def user_id=(value)
      @user_id = value
    end

    def validate_carriers(response)
      @error = []
      @error << response['data']['peer']['forbidden']['message'] if response['data']['peer']['forbidden']
      @error << ('Name ' + response['data']['name']['minLength']['message'].downcase) if response['data']['name']['minLength']
      @error << ('Server ' + response['data']['gateways.0.server']['minLength']['message'].downcase) if response['data']['gateways.0.server']['minLength']
    end

    def validate_users(response)
      @error = []
      @error << ('Email ' + response['data']['email']['minLength']['message'].downcase) if response['data']['email']['minLength']['message']
      @error << ('First Name ' + response['data']['first_name']['minLength']['message'].downcase) if response['data']['first_name']['minLength']['message']
      @error << ('Last Name ' + response['data']['last_name']['minLength']['message'].downcase) if response['data']['last_name']['minLength']['message']
    end

    private

    def auth_token(credentials)
      data = {
          credentials: credentials,
          account_name: @account_name
      }
      make_request('put', data, 'user_auth')
    end

    def make_request(type = 'get', params = {}, link_end = 'accounts')
      uri = URI.parse("http://#{@url}#{link_end}")

      request = get_request_type(type, uri)

      request['X-Auth-Token'] = @auth_token if @auth_token.present?

      request.content_type = 'application/json'
      request.body = JSON.dump({ data: params }) unless params.empty?

      req_options = {
          use_ssl: uri.scheme == 'https',
      }

      response = Net::HTTP.start(uri.hostname, uri.port, req_options) do |http|
        http.request(request)
      end

      response = JSON.parse(response.body)
      parse_response_for_errors(response)
      response
    end

    def parse_response_for_errors(response)
      if response['status'] == 'error'
        @error = if response['error'].to_i == 400
                   if response['data'] == 'not_reconcilable'
                     ['DID mumber does not conform to E.164 format']
                   else
                     [response['message']]
                   end
                 elsif response['error'].to_i == 404
                   response['data']['not_found'] ? [response['data']['not_found']] : [response['data']['message']]
                 else
                   [response['data']['message']]
                 end
      end
    end

    def get_request_type(type, uri)
      type.downcase!
      if type == 'post'
        Net::HTTP::Post.new(uri)
      elsif type == 'put'
        Net::HTTP::Put.new(uri)
      elsif type == 'patch'
        Net::HTTP::Patch.new(uri)
      elsif type == 'delete'
        Net::HTTP::Delete.new(uri)
      else
        Net::HTTP::Get.new(uri)
      end
    end
  end
end

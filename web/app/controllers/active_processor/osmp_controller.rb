# -*- encoding : utf-8 -*-
class ActiveProcessor::OsmpController < ActiveProcessor::BaseController
  before_action :check_localization

  def index
    redirect_to(controller: '/callc', action: 'main') && (return false)
  end

  def pay
    redirect_to(controller: '/callc', action: 'main') && (return false)
  end

  def notify
    return false if limited

    ActiveProcessor.debug('SMP#notify')
    transaction = {command: params[:command].to_s, amount: params[:sum].to_f, id: params[:txn_id].to_i}
    transaction[:user] = User.where(['username = ?', params[:account]]).first

    if !params[:account] || params[:account].to_s.length == 0 || !transaction[:user] || !transaction[:user] || !transaction[:user].respond_to?(:username)
      ActiveProcessor.debug("  > Account: #{params[:account]}")
      user_not_found_response(transaction[:id]) && (return false)
    end

    unless params[:command] && %w[pay check].include?(params[:command])
      ActiveProcessor.debug("  > Command: #{params[:command]}")
      fail_request(transaction[:id], 'Bad command.') && (return false)
    end

    if !params[:sum] or params[:sum].to_f <= 0
      ActiveProcessor.debug("  > Sum: #{params[:sum]}")
      fail_request(transaction[:id], 'Bad sum.') && (return false)
    end

    if !params[:txn_id] or params[:txn_id].to_i <= 0
      ActiveProcessor.debug("  > Tnx_id: #{params[:txn_id]}")
      fail_request(transaction[:id], 'Bad transaction ID.') && (return false)
    end

    if !params[:account] or params[:account].to_s.length == 0 or !transaction[:user]
      ActiveProcessor.debug("  > Account: #{params[:account]}")
      fail_request(transaction[:id], 'Bad Account.') && (return false)
    end

    if params[:command] == 'pay' && !params[:txn_date]
      ActiveProcessor.debug("  > Date: #{params[:txn_date]}")
      fail_request(transaction[:id], 'Bad transaction date.') && (return false)
    end

    begin
      ActiveProcessor.debug('OSMP accessed.')
      @engine = ::GatewayEngineHook.find(:first, {engine: params[:engine], gateway: params[:gateway], for_user: transaction[:user].id}).enabled_by(transaction[:user].owner_id)
      @gateway = @engine.query
      if @gateway and @engine
        transaction[:date] = params[:txn_date]
        transaction[:money_with_tax] = transaction[:amount].to_f
        transaction[:money] = ActiveProcessor.configuration.substract_tax.call(transaction[:user], transaction[:amount].to_f).to_f
        transaction[:tax] = transaction[:money_with_tax] - transaction[:money]
        transaction[:currency] = @gateway.get(:config, 'default_geteway_currency')
        ActiveProcessor.debug("  > COMMAND :#{transaction[:command]}")
        case transaction[:command].to_s
          when 'check' then
            ActiveProcessor.debug('  > CHECKING')
            render(xml: @gateway.check(transaction)) && (return false)
          when 'pay' then
            ActiveProcessor.debug('  > PAY')
            payment = Payment.where(['date_added = ? AND paymenttype = ? AND transaction_id = ?', transaction[:date], [params[:engine], params[:gateway]].join('_'), transaction[:id]]).first
            if payment
              render(xml: @gateway.error_response(params[:txn_id])) && (return false)
            else
              error_notice = ''
              @engine.pay_with(@gateway, request.remote_ip, error_notice, params.merge(transaction: transaction))
              payment = Payment.where(['date_added = ? AND paymenttype = ? AND transaction_id = ?', transaction[:date], [params[:engine], params[:gateway]].join('_'), transaction[:id]]).first
              if payment
                render(xml: @gateway.payment_status(payment)) && (return false)
              else
                render(xml: @gateway.error_response(params[:txn_id])) && (return false)
              end
            end
            redirect_to(action: :index) && (return false)
        end
      else
        fail_request(transaction[:id], 'Wrong request parameters.') && (return false)
      end
    rescue => exception
      MorLog.log_exception(exception, transaction[:id], 'OSMP_CONTROLLER', 'NOTIFY')
      ActiveProcessor.debug('  > EXPCEPTION IN OSMP')
      fail_request(transaction[:id], 'Internal error.') && (return false)

    end
  end

  private

  def fail_request(tnx_id, comment)
    xml = Builder::XmlMarkup.new
    xml.instruct!(:xml, :version => "1.0")
    render :xml => xml.response {
      xml.osmp_txn_id(tnx_id)
      xml.result(300)
      xml.comment(comment)
    }
  end

  # a little duplication with ospm lib
  def user_not_found_response(tnx_id)
    xml = Builder::XmlMarkup.new
    xml.instruct!(:xml, :version => "1.0")
    render :xml => xml.response {
      xml.osmp_txn_id(tnx_id)
      xml.result(5)
      xml.comment("The subscribers ID is not found (Wrong number)")
    }
  end

  def limited
    last_payment = Payment.where("paymenttype NOT IN ('manual', 'credit note', 'invoice', 'voucher', 'subscription', 'Card')").last
    if (not payment_gateway_active?) and last_payment and (last_payment.date_added > (Time.now - 1.day))
      xml = Builder::XmlMarkup.new
      xml.instruct!(:xml, :version => "1.0")
      render :xml => xml.response {
          xml.error(_('payment_gateway_restriction_for_second_time'))
      }
      return true
    end
    return false
  end
end

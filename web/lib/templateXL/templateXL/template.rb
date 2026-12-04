require 'rubyXL'
require 'rubyXL/convenience_methods' # change_contents etc. (built in before rubyXL 3.4)
require 'xlsx_parser_patch'
require 'legacy_worksheet_patch'
require 'reference_patch'

module TemplateXL
  class Template
    def initialize(template_path, save_path, inv_user_owner_id, number_precision = 0)
      parent_template_path = template_path.split('/')[0..-2].join('/')
      parent_save_path = save_path.split('/')[0..-2].join('/')
      if File.exist?(template_path)
        begin
          system("chmod 777 -R #{parent_save_path}")
          system("chmod 777 -R #{parent_template_path}")
          system("chmod +t #{parent_template_path}")
          @workbook = RubyXL::Parser.parse(template_path)
        rescue => err
          MorLog.my_debug(
            "XLSX Debug (#{Time.now.strftime('%Y-%m-%d %H:%M:%S')}) -> "\
            "Failed to apply template. Error: #{err.message}"
          )
          @workbook = RubyXL::Workbook.new
        end
      else
        @workbook = RubyXL::Workbook.new
      end

      @number_precision = number_precision
      @save_path = save_path
      @details, @lines_details, @user_details = [{}, {}, {}]
      @inv_user_owner_id = inv_user_owner_id
      initialize_coordinates
    end

    # This method uses assign_cell_coordinates to collect
    # The method - coordinate pairs that will be added to the template
    # Then it makes the final iteration to modify the key values so they could be evaluated through eval.
    # Finally, the values that come from evaluated hash keys are added to the correspoding cells in the XLSX file.
    def generate
      debug_id = "XLSX Debug - Invoice: #{invoice.number} (#{Time.now.strftime('%Y-%m-%d %H:%M:%S')}) ->"
      exrate = invoice.invoice_exchange_rate.to_d
      # Ticket #15135 in order to fix tax_amount we round price_with_tax and price values before substraction.
      price_with_vat = nice_value(invoice.raw_price_with_vat.to_d, @number_precision).to_d
      price_without_vat = nice_value(invoice.raw_price.to_d, @number_precision).to_d
      tax_amount = (price_with_vat - price_without_vat) * exrate

      if !@details.blank? or !@lines_details.blank?
        worksheet = @workbook.worksheets.first # (old rubyXL: @workbook.first)

        if Confline.get_value('invoice_show_balance_line', @inv_user_owner_id).to_i == 1
          debt, debt_with_tax, total_amount_due = balance_line
        else
          @details.delete_if { |key, value| %w[invoice.debt invoice.debt_tax invoice.total_amount_due].include?(key) }
        end
        client = User.where(id: eval("@invoice.user_id").to_i).first

      @user_details.each do |key, value|
        next if value == [-1, -1]
          x, y = value
          begin
            value = key == 'users.clientid' ? client.clientid : client.agreement_number
            add_cell(x, y, value, worksheet)
          rescue NoMethodError => err
            #Somebody messed with Cell_x6_inv_line conflines
            MorLog.my_debug("#{debug_id} Crash in user details: #{err.message}") # (old line named a block variable here)
          end
        end
        begin
          x2 = @details['invoice.client_details1'].first
          @details.each do |key, value|
            next if value == [-1, -1]
            x, y = value
            value = case key
                      when 'invoice.client_details5'
                        # client_details5 should show destination group name, not id
                        direction_id = eval("@#{key}")
                        Direction.where(id: direction_id).first.try(:name).to_s
                      when 'invoice.price'
                        decimal_if_string_present(nice_value((invoice.raw_price.to_d + invoice.raw_discount.to_d) * exrate, @number_precision))
                      when 'invoice.price_with_vat'
                        decimal_if_string_present(nice_value((invoice.raw_price_with_vat.to_d + invoice.raw_discount_with_vat.to_d) * exrate, @number_precision))
                      when 'invoice.discount'
                        decimal_if_string_present(nice_value(invoice.raw_discount.to_d * exrate, @number_precision))
                      when 'invoice.discount_with_vat'
                        decimal_if_string_present(nice_value(invoice.raw_discount_with_vat.to_d * exrate, @number_precision))
                      when 'invoice.sum'
                        decimal_if_string_present(nice_value(invoice.raw_price.to_d * exrate, @number_precision))
                      when 'invoice.sum_with_vat'
                        decimal_if_string_present(nice_value(invoice.raw_price_with_vat.to_d * exrate, @number_precision))
                      when 'invoice.exchange_rate'
                        decimal_if_string_present(nice_value(eval("@#{key}"), @number_precision))
                      when 'invoice.debt'
                        decimal_if_string_present(nice_value(debt, @number_precision))
                      when 'invoice.debt_tax'
                        decimal_if_string_present(nice_value(debt_with_tax, @number_precision))
                      when 'invoice.total_amount_due'
                        decimal_if_string_present(nice_value(total_amount_due, @number_precision))
                      when 'invoice.client_name'
                        client.nice_name
                      when 'invoice.vat_amount'
                        decimal_if_string_present(nice_value(tax_amount, @number_precision))
                      else
                        nice_value(eval("@#{key}"), @number_precision)
                    end
            if key.match(/invoice.client_details[1-6]/)
              x = x2
              x2 += 1 if value.present?
            end
            add_cell(x, y, value, worksheet)
          end
        rescue NoMethodError => err
          #Somebody messed with Cell_x6_inv_line conflines
          MorLog.my_debug("#{debug_id} Crash in details: #{err.message}") # (old line named a block variable here)
        end
        invoicedetails_lines = eval(@lines)
        invoicedetails_lines_size = invoicedetails_lines.size
        invoicedetails_lines.each_with_index do |invoicedetails, invoicedetails_index|
          ongoing_row = -1
          @lines_details.each do |key, value|
            next if value == [-1, -1]
            x, y = value
            begin
              value = if ['invoicedetails.price'].include?(key)
                        decimal_if_string_present(nice_value(invoicedetails.converted_price(exrate) + invoicedetails.converted_discount(exrate), @number_precision))
                      elsif ['invoicedetails.discount'].include?(key)
                        decimal_if_string_present(nice_value(invoicedetails.converted_discount(exrate), @number_precision))
                      elsif ['invoicedetails.sum'].include?(key)
                        decimal_if_string_present(nice_value(invoicedetails.converted_price(exrate), @number_precision))
                      elsif ['invoicedetails.total_time'].include?(key)
                        duration = invoicedetails.nice_total_time
                        m_format = Confline.get_value('Duration_Format').to_s == 'M'
                        global_separator = Confline.get_value('Global_Number_Decimal', 0).to_s
                        decimal_places = Confline.get_value('Duration_Format_Minute_Precision')
                        m_format ? nice_value(duration.gsub(global_separator, '.'), decimal_places).to_d : duration
                      else
                        nice_value(eval(key))
                      end

              add_cell(x, y, (value.nil? ? '' : value), worksheet)
              x = x.next
              ongoing_row = x if x > ongoing_row
              @lines_details[key] = [x, y]
            rescue NoMethodError => err
              #Somebody messed with Cell_x6_inv_line conflines
              MorLog.my_debug("#{debug_id} Crash in line details: #{err.message}") # (old line named a block variable here)
            end
          end
          worksheet.insert_row(ongoing_row) if ongoing_row > 0 && invoicedetails_lines_size != (invoicedetails_index + 1)
        end
      end
    end

    def add_cell(x, y, value, worksheet)
      cell = worksheet.try(:[], x).try(:[], y)
      if cell
        cell.change_contents(value)
      else
        worksheet.add_cell(x, y, value)
      end
    end

    def content
      data = File.open(@save_path).try(:read)
      data
    end

    def save
      # (/tmp/mor/invoices was made by the old installer; a fresh container does not have it)
      FileUtils.mkdir_p(File.dirname(@save_path))
      @workbook.write(@save_path)
    end

    def test
      worksheet_hash = {}
      worksheet = @workbook.worksheets.first

      worksheet.each do |row|
        row && row.cells.each do |cell|
          if cell.is_a?(RubyXL::Cell)
            coord = RubyXL::Reference.ind2ref(cell.row, cell.column)
            value = cell.value.to_s
            worksheet_hash[coord] = value
          end
        end
      end

      worksheet_hash
    end

    private

    def decimal_if_string_present(value)
      value.to_d if value.present?
    end

    def nice_value(value,digits = 0)
      if value.is_a?(Time)
        value = value.strftime('%Y-%m-%d')
      end

      if (digits == 0) || !value.is_a?(Numeric)
        return value
      else
        n = ''
        n = sprintf("%0.#{digits}f", value) if value
        return n
      end
    end

    def balance_line
      exrate = invoice.invoice_exchange_rate.to_d
      price_with_vat = invoice.raw_price_with_vat.to_d
      no_result = ['', '', price_with_vat * exrate]

      if invoice = Invoice.where(number: eval('@invoice.number')).first
        user = invoice.user
        first_day = invoice.period_start.to_s[8, 2]
        last_day = invoice.period_end.to_s[8, 2]
        year = invoice.period_start.to_s[0, 4]
        month = invoice.period_start.to_s[5, 2].to_i.to_s
        if (first_day.to_i == 1) && (last_day.to_i == Invoice.last_day_of_month(year, month).to_i)
          action = Action.where(user_id: invoice.user_id, action: 'user_balance_at_month_end', data: "#{year}-#{month}").first
          if action
            inv_calls_price = 0.0
            inv_details = invoice.invoicedetails
            inv_details.each { |id| inv_calls_price += id.read_attribute(:price).to_d if id.invdet_type == 0 }

            owned_balance = (action.data2.to_d * (-1)) - inv_calls_price.to_d

            owned_balance_with_tax = owned_balance.to_d + user.get_tax.count_tax_amount(owned_balance.to_d)

            total_amount_due = price_with_vat + owned_balance_with_tax.to_f
            MorLog.my_debug(total_amount_due)
            return owned_balance * exrate, owned_balance_with_tax * exrate, total_amount_due * exrate
          else
            MorLog.my_debug("Balance will not be shown because not found balance at the end of month, invoice id: #{invoice.id}")
            return no_result
          end
        else
          MorLog.my_debug("Balance will not be shown because invoice is not for whole month, invoice id: #{invoice.id}")
          return no_result
        end

        return no_result
      else
        return no_result
      end
    end
  end
end

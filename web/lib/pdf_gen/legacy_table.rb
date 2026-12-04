# -*- encoding : utf-8 -*-
# PDF tables the way the old app drew them.
#
# The old app (prawn 0.12 + prawn-layout 0.8.4) called
#   pdf.table(rows, headers: [...], font_size: 10, border_style: :grid, row_colors: [...],
#             align: {1 => :right}, align_headers: {...}, column_widths: {0 => 350}, width: 550)
# with cells given as strings or as hashes like {text: 'x', colspan: 2, borders: [:top], ...}.
# The newer prawn-table gem uses different option and cell names, so every invoice, statement and
# report PDF failed. This is the prawn-layout 0.8.4 table code (same licence as prawn), kept as it
# was and adjusted only where prawn 2.x changed, so the PDFs keep the same layout as before.
# A block passed to pdf.table (column(0).style ...) was ignored by prawn-layout and is ignored here.
module Prawn
  class LegacyTable
    NUMBER_PATTERN = /^-?(?:0|[1-9]\d*)(?:\.\d+(?:[eE][+-]?\d+)?)?$/

    OPTIONS = %i[font_size border_style border_width position headers row_colors align align_headers
                 header_text_color border_color horizontal_padding vertical_padding padding column_widths
                 width header_color].freeze

    attr_reader :column_widths

    def initialize(data, document, options = {})
      raise ArgumentError, 'PDF table: data must be a non-empty list of rows' if data.blank?
      raise ArgumentError, 'PDF table: every row must be a list of cells' unless data.all? { |e| e.is_a?(Array) }

      @data = data
      @document = document
      unknown = options.keys - OPTIONS
      raise ArgumentError, "PDF table: unknown options #{unknown.inspect}" if unknown.any?

      @config = {font_size: 12, border_width: 1, position: :left, horizontal_padding: 5, vertical_padding: 5}
      @config.update(options)
      if (padding = options[:padding])
        @config.update(horizontal_padding: padding, vertical_padding: padding)
      end
      @config[:row_colors] = %w[ffffff cccccc] if options[:row_colors] == :pdf_writer
      # (dup: next_row_color rotates the list, and the caller's array must stay as it was)
      @config[:row_colors] = @config[:row_colors].dup if @config[:row_colors].is_a?(Array)
      @config[:original_row_colors] = @config[:row_colors].dup if @config[:row_colors]

      calculate_column_widths(options[:column_widths], options[:width])
    end

    def width
      @column_widths.inject(0) { |s, r| s + r }
    end

    def draw
      @parent_bounds = @document.bounds
      case c(:position)
      when :center
        x = (@document.bounds.width - width) / 2.0
        dy = @document.bounds.absolute_top - @document.y
        final_pos = nil
        @document.bounding_box([x, @parent_bounds.top], width: width) do
          @document.move_down(dy)
          generate_table
          final_pos = @document.y
        end
        @document.y = final_pos
      when Numeric
        x, y = c(:position), @document.cursor
        final_pos = nil
        @document.bounding_box([x, y], width: width) do
          generate_table
          final_pos = @document.y
        end
        @document.y = final_pos
      else
        generate_table
      end
    end

    private

    def c(key)
      @config[key]
    end

    def cell_text(cell)
      (cell.is_a?(Hash) ? cell[:text] : cell).to_s
    end

    def calculate_column_widths(manual_widths = nil, width = nil)
      @column_widths = [0] * @data[0].inject(0) { |acc, e| acc + ((e.is_a?(Hash) && e.key?(:colspan)) ? e[:colspan] : 1) }
      renderable_data.each do |row|
        colspan = 0
        row.each_with_index do |cell, i|
          length = cell_text(cell).lines.map { |e| @document.width_of(e, size: c(:font_size)) }.max.to_f +
                   2 * c(:horizontal_padding)
          @column_widths[i + colspan] = length.ceil if length > @column_widths[i + colspan].to_f
          colspan += cell[:colspan] - 1 if cell.is_a?(Hash) && cell[:colspan]
        end
      end
      fit_within_bounds(manual_widths, width)
    end

    def fit_within_bounds(manual_widths, width)
      manual_width = 0
      manual_widths&.each { |k, v| @column_widths[k] = v; manual_width += v }
      max_width = width || @document.margin_box.width
      calculated_width = @column_widths.inject { |sum, e| sum + e }
      if calculated_width > max_width
        shrink_by = (max_width - manual_width).to_f / (calculated_width - manual_width)
        @column_widths.each_with_index { |col, i| @column_widths[i] = col * shrink_by if manual_widths.nil? || manual_widths[i].nil? }
      elsif width && calculated_width < width
        grow_by = (width - manual_width).to_f / (calculated_width - manual_width)
        @column_widths.each_with_index { |col, i| @column_widths[i] = col * grow_by if manual_widths.nil? || manual_widths[i].nil? }
      end
    end

    def renderable_data
      c(:headers) ? [c(:headers)] + @data : @data
    end

    def generate_table
      page_contents = []
      y_pos = @document.y
      @document.font_size(c(:font_size)) do
        renderable_data.each_with_index do |row, index|
          block = CellBlock.new(@document)
          if c(:row_colors).is_a?(Hash)
            real_index = index
            real_index -= 1 if c(:headers)
            color = c(:row_colors)[real_index]
            block.background_color = color if color
          end

          col_index = 0
          row.each do |e|
            align = c(:align).is_a?(Hash) ? c(:align)[col_index] : c(:align)
            align ||= e.to_s =~ NUMBER_PATTERN ? :right : :left

            if e.is_a?(Cell)
              e.document = @document
              e.width = @column_widths[col_index]
              e.horizontal_padding = c(:horizontal_padding)
              e.vertical_padding = c(:vertical_padding)
              e.border_width = c(:border_width)
              e.border_style = :sides
              e.align = align
              block << e
            else
              width = if e.is_a?(Hash) && e.key?(:colspan)
                        @column_widths.slice(col_index, e[:colspan]).inject { |sum, w| sum + w }
                      else
                        @column_widths[col_index]
                      end
              cell_options = {document: @document, text: cell_text(e), width: width,
                              horizontal_padding: c(:horizontal_padding), vertical_padding: c(:vertical_padding),
                              border_width: c(:border_width), border_style: :sides, align: align}
              if e.is_a?(Hash)
                opts = e.dup
                opts.delete(:colspan)
                cell_options.update(opts)
              end
              block << Cell.new(cell_options)
            end
            col_index += (e.is_a?(Hash) && e.key?(:colspan)) ? e[:colspan] : 1
          end

          bbox = @parent_bounds.stretchy? ? @document.margin_box : @parent_bounds
          if block.height > y_pos - bbox.absolute_bottom
            if c(:headers) && page_contents.length == 1
              @parent_bounds.move_past_bottom
              y_pos = @document.y
            else
              draw_page(page_contents)
              @parent_bounds.move_past_bottom
              if c(:headers) && page_contents.any?
                page_contents = [page_contents[0]]
                y_pos = @document.y - page_contents[0].height
              else
                page_contents = []
                y_pos = @document.y
              end
            end
          end

          page_contents << block
          y_pos -= block.height
          draw_page(page_contents) if index == renderable_data.length - 1
        end
      end
    end

    def draw_page(contents)
      return if contents.empty?

      if c(:border_style) == :underline_header
        contents.each { |e| e.border_style = :none }
        contents.first.border_style = :bottom_only if c(:headers)
      elsif c(:border_style) == :grid || contents.length == 1
        contents.each { |e| e.border_style = :all }
      else
        contents.first.border_style = c(:headers) ? :all : :no_bottom
        contents.last.border_style = :no_top
      end

      if c(:headers)
        contents.first.cells.each_with_index do |e, i|
          align = nil
          align = c(:align_headers).is_a?(Hash) ? c(:align_headers)[i] : c(:align_headers) if c(:align_headers)
          e.align = align if align
          e.text_color = c(:header_text_color) if c(:header_text_color)
          e.background_color = c(:header_color) if c(:header_color)
        end
      end

      contents.each do |x|
        x.background_color = next_row_color if !x.background_color && c(:row_colors)
        x.border_color = c(:border_color) if c(:border_color)
        x.draw
      end
      reset_row_colors
    end

    def next_row_color
      return if c(:row_colors).is_a?(Hash)

      color = c(:row_colors).shift
      c(:row_colors).push(color)
      color
    end

    def reset_row_colors
      @config[:row_colors] = c(:original_row_colors).dup if c(:row_colors)
    end

    class Cell
      def initialize(options = {})
        @point = options[:point]
        @document = options[:document]
        @text = options[:text].to_s
        @text_color = options[:text_color]
        @width = options[:width]
        @height = options[:height]
        @borders = options[:borders]
        @border_width = options[:border_width] || 1
        @border_style = options[:border_style] || :all
        @border_color = options[:border_color]
        @background_color = options[:background_color]
        @align = options[:align] || :left
        @font_size = options[:font_size]
        @font_style = options[:font_style]
        @horizontal_padding = options[:horizontal_padding] || 0
        @vertical_padding = options[:vertical_padding] || 0
        @horizontal_padding = @vertical_padding = options[:padding] if options[:padding]
      end

      attr_accessor :point, :border_style, :border_width, :background_color, :document, :horizontal_padding,
                    :vertical_padding, :align, :borders, :text_color, :border_color, :font_size, :font_style
      attr_writer :height, :width

      def to_s
        @text
      end

      def text_area_width
        width - 2 * @horizontal_padding
      end

      def width
        @width || @document.width_of(@text, size: @font_size) + 2 * @horizontal_padding
      end

      def height
        @height || text_area_height + 2 * @vertical_padding
      end

      def text_area_height
        if @font_size
          @document.font_size(@font_size) { return @document.height_of(@text, width: text_area_width) }
        end
        @document.height_of(@text, width: text_area_width)
      end

      def draw
        margin = @border_width / 2.0
        if @background_color
          old_color = @document.fill_color || '000000'
          @document.fill_color(@background_color)
          h = borders.include?(:bottom) ? height - (2 * margin) : height + margin
          @document.fill_rectangle([x, y], width, h)
          @document.fill_color(old_color)
        end

        if @border_width > 0
          @document.save_graphics_state do
            @document.line_width = @border_width
            @document.stroke_color(@border_color) if @border_color
            @document.stroke_line([x, y + margin], [x, y - height - margin]) if borders.include?(:left)
            @document.stroke_line([x + width, y + margin], [x + width, y - height - margin]) if borders.include?(:right)
            @document.stroke_line([x, y], [x + width, y]) if borders.include?(:top)
            @document.stroke_line([x, y - height], [x + width, y - height]) if borders.include?(:bottom)
          end
        end

        @document.bounding_box([x + @horizontal_padding, y - @vertical_padding],
                               width: text_area_width, height: height - @vertical_padding) do
          @document.move_down((@document.font.line_gap + @document.font.descender) / 2)
          options = {align: @align, final_gap: false}
          options[:size] = @font_size if @font_size
          options[:style] = @font_style if @font_style
          old_color = @document.fill_color || '000000'
          @document.fill_color(@text_color) if @text_color
          @document.text(@text, options)
          @document.fill_color(old_color)
        end
      end

      private

      def x
        @point[0]
      end

      def y
        @point[1]
      end

      def borders
        @borders ||= case @border_style
                     when :all then %i[top left right bottom]
                     when :sides then %i[left right]
                     when :no_top then %i[left right bottom]
                     when :no_bottom then %i[left right top]
                     when :bottom_only then [:bottom]
                     else []
                     end
      end
    end

    class CellBlock
      def initialize(document)
        @document = document
        @cells = []
        @width = 0
        @height = 0
      end

      attr_reader :width, :height, :cells
      attr_accessor :background_color, :text_color, :border_color

      def <<(cell)
        @cells << cell
        @height = cell.height if cell.height > @height
        @width += cell.width
        self
      end

      def draw
        y = @document.y
        x = @document.bounds.left_side
        @cells.each do |e|
          e.point = [x - @document.bounds.absolute_left, y - @document.bounds.absolute_bottom]
          e.height = @height
          e.background_color ||= @background_color
          e.text_color ||= @text_color
          e.border_color ||= @border_color
          e.draw
          x += e.width
        end
        @document.y = y - @height
      end

      def border_width
        @cells[0].border_width
      end

      def border_style=(s)
        @cells.each { |e| e.border_style = s }
      end

      def align=(align)
        @cells.each { |e| e.align = align }
      end

      def border_style
        @cells[0].border_style
      end
    end
  end

  # prawn-table adds its own pdf.table to every new document (Prawn::Document.extensions);
  # this one takes its place.
  class LegacyTable
    module Interface
      def table(data, options = {}, &_ignored)
        Prawn::LegacyTable.new(data, self, options).draw
      end
    end
  end
end

Prawn::Document.extensions.delete(Prawn::Table::Interface) if defined?(Prawn::Table::Interface)
Prawn::Document.extensions << Prawn::LegacyTable::Interface unless Prawn::Document.extensions.include?(Prawn::LegacyTable::Interface)

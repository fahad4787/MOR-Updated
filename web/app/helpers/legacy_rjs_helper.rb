# Rails 3.1 removed the RJS helper `update_page`. Three old views still use it inside <script> blocks
# to show or hide form rows (services, cardgroups). This small version writes the same effect as plain
# JavaScript, without Prototype.
module LegacyRjsHelper
  class PageGenerator
    def initialize
      @lines = []
    end

    def show(*ids)
      ids.each { |id| @lines << "var e = document.getElementById(#{id.to_s.to_json}); if (e) { e.style.display = ''; }" }
    end

    def hide(*ids)
      ids.each { |id| @lines << "var e = document.getElementById(#{id.to_s.to_json}); if (e) { e.style.display = 'none'; }" }
    end

    def to_s
      @lines.map { |l| "(function(){ #{l} })();" }.join("\n")
    end
  end

  def update_page
    page = PageGenerator.new
    yield page
    page.to_s.html_safe
  end

  # Old Scriptaculous effect; :appear shows and :fade hides the element at once.
  def visual_effect(effect, id, _options = {})
    page = PageGenerator.new
    %i[fade puff blind_up switch_off drop_out].include?(effect.to_sym) ? page.hide(id) : page.show(id)
    page.to_s.html_safe
  end
end

# -*- encoding : utf-8 -*-
module IvrHelper

  def make_tooltip(block, actions, extensions)
    sumary_tool_tip = []
    sumary_tool_tip << "#{block.name}<br />#{_('Timeout_Response')}: #{block.timeout_response}<br />#{_('Timeout_Digits')}: #{block.timeout_digits}<br /><br /> #{_('Actions')}:<br />"
    for action in actions do
      sumary_tool_tip << "#{action.name}: #{action.data1}"
      sumary_tool_tip << "=#{action.data2}" if action.data3 && !action.data2.empty?
      sumary_tool_tip << ",&nbsp;#{_('Invalid_extension_IVR')}: #{get_invalid_ivr_extension(action)}" if action.name == 'Dial Extension'
      sumary_tool_tip << '<br />'
    end

    sumary_tool_tip << "<br />#{_('Extensions')}:<br />"
    for extension in extensions
      sumary_tool_tip << "#{extension.exten}: #{extension.goto_ivr_block.name}<br />"
    end
    sumary_tool_tip.join('')
  end

  def draw_block(block, x, y, context, text_div, small = nil)
    line_nr = 0
    line_height = 12
    top_spacing = 6
    max_text_lenght = 20
    box_height = 203
    box_width = 150
    small_cell_width = 30
    small_cell_height = box_height / 7
    text_top_align = 8
    text_left_align = 10
    actions = block.ivr_actions
    extensions = block.ivr_extensions

    content = []
    sumary_tool_tip = make_tooltip(block, actions, extensions)

    content << "document.getElementById('#{text_div}').innerHTML +=  \"<div id = 'block_name' style='position:absolute; white-space: nowrap; font-weight: bold; top: #{y + top_spacing + line_nr * line_height}px; left: #{x + 40}px;' ><a href='#' onclick=\\\"new Ajax.Updater('edit_window', '#{Web_Dir}/ivr/refresh_edit_window?block_id=#{block.id}', {asynchronous:true, evalScripts:true}); return false;\\\"  onmouseover=\\\"Tip('#{sumary_tool_tip}')\\\" onmouseout = \\\"UnTip()\\\">#{block.name}<\\\/a><\\\/div>\";"

    if small.nil?
      line_nr += 1
      content << "document.getElementById('#{text_div}').innerHTML += \"<div id = 'block_name' style='position:absolute; white-space: nowrap;  top: #{y + top_spacing + line_nr * line_height}px; left: #{x + 40}px;' ><a onmouseover=\\\"Tip(\'#{_('Timeout_Response')}: #{block.timeout_response}\')\\\" onmouseout = \\\"UnTip()\\\">#{_('Timeout_Response')}: #{block.timeout_response}<\\\/a><\\\/div>\";"
      line_nr += 1
      content << "document.getElementById('#{text_div}').innerHTML += \"<div id = 'block_name' style='position:absolute; white-space: nowrap;  top: #{y + top_spacing + line_nr * line_height}px; left: #{x + 40}px;' ><a onmouseover=\\\"Tip(\'#{_('Timeout_Digits')}: #{block.timeout_digits}\')\\\" onmouseout = \\\"UnTip()\\\">#{_('Timeout_Digits')}: #{block.timeout_digits}<\\\/a><\\\/div>\";"
      line_nr += 2
      i = 0
      7.times do
        content << "#{context}.strokeRect(#{x}, #{y + i * small_cell_height}, #{small_cell_width}, #{small_cell_height});"
        content << "#{context}.strokeRect(#{x + box_width + small_cell_width}, #{y + i * small_cell_height}, #{small_cell_width}, #{small_cell_height});"
        i += 1
      end

      for exten in block.ivr_extensions do
        if exten.exten.to_i != 0 || exten.exten == '0'
          pos = exten.exten.to_i
        else
          case exten.exten
            when '#'
              pos = 10
            when '*'
              pos = 11
            when 'i'
              pos = 12
            when 't'
              pos = 13
          end
        end
        content << "document.getElementById('#{text_div}').innerHTML+=\"<div id = 'block_name' style='position:absolute; white-space: nowrap; font-weight: bold; top: #{y + (pos%7) * small_cell_height + text_top_align}px; left: #{x + ((pos / 7) * (box_width + small_cell_width) + text_left_align)}px;' >#{exten.exten}<\\\/div>\";"
      end
      content << "document.getElementById('#{text_div}').innerHTML+=\"<div id = 'block_name' style='position:absolute; white-space: nowrap; font-weight: bold; top: #{y + top_spacing + line_nr * line_height}px; left: #{x + 40}px;' >#{_("Actions")}:<\\\/div>\";"

      for action in actions do
        line_nr += 1
        case action.name
          when 'Delay'
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='block_delay' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 40}px;'><a onmouseover=\\\"Tip(\'#{action.name}: #{action.data1}\')\\\" onmouseout = \\\"UnTip()\\\">#{action.name}: #{action.data1}<\\\/a><\\\/div>\";"
          when 'Hangup'
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='block_hangup' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 40}px;'><a onmouseover=\\\"Tip(\'#{action.name}: #{action.data1}\')\\\" onmouseout = \\\"UnTip()\\\">#{action.name}: #{action.data1}<\\\/a><\\\/div>\";"
          when 'Debug'
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='block_debug' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 40}px;'><a onmouseover=\\\"Tip(\'#{action.name}: #{action.data1}\')\\\" onmouseout = \\\"UnTip()\\\">#{action.name}<\\\/a><\\\/div>\";"
            line_nr += 1
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='block_debug2' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 50}px;'>#{check_string_length(action.data1, max_text_lenght)}<\\\/div>\";"
          when 'Action log'
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='action_log' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 40}px;'><a onmouseover=\\\"Tip(\'#{action.name}: #{action.data1}\')\\\" onmouseout = \\\"UnTip()\\\">#{action.name}:<\\\/a><\\\/div>\";"
            line_nr += 1
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='action_log2' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 50}px;'>#{check_string_length(action.data1, max_text_lenght)}<\\\/div>\";"
          when 'Playback'
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='block_playback' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 40}px;'><a onmouseover=\\\"Tip(\'#{action.name}: #{action.data1} - #{action.data2}\')\\\" onmouseout = \\\"UnTip()\\\">#{action.name}:<\\\/a><\\\/div>\";"
            line_nr += 1
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='block_playback2' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 50}px;'>#{check_string_length(action.data1 + ' - ' + action.data2, max_text_lenght)}<\\\/div>\";"
          when 'Dial Extension'
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='block_invalid_extension' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 40}px;'><a onmouseover=\\\"Tip(\'#{action.name}: #{action.data1} - #{action.data2}<br/>Invalid Extension IVR: #{get_invalid_ivr_extension(action).to_s} \')\\\" onmouseout = \\\"UnTip()\\\">#{action.name}:<\\\/a><\\\/div>\";"
            line_nr += 1
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='block_invalid_extension2' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 50}px;'>#{check_string_length(action.data1 + ' - ' + action.data2, max_text_lenght)}<\\\/div>\";"
            line_nr += 1
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='block_invalid_extension3' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 50}px;'> #{check_string_length(_('Invalid_extension_IVR') + ': ' + get_invalid_ivr_extension(action).to_s, max_text_lenght)}<\\\/div>\";"
          when 'Change Voice'
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='block_voice' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 40}px;'><a onmouseover=\\\"Tip(\'#{action.name}: #{action.data1}\')\\\" onmouseout = \\\"UnTip()\\\">#{action.name}:<\\\/a><\\\/div>\";"
            line_nr += 1
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='block_voice2' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 50}px;'>#{check_string_length(action.data1, max_text_lenght)}<\\\/div>\";"
          when 'Transfer To'
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='block_goto' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 40}px;'><a onmouseover=\\\"Tip(\'#{action.name}: #{action.data1}\')\\\" onmouseout = \\\"UnTip()\\\">#{action.name}:<\\\/a><\\\/div>\";"
            line_nr += 1
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='block_goto2' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 50}px;'>#{check_string_length(action.data1.to_s + ':' + action.data2.to_s, max_text_lenght)}<\\\/div>\";"
          when 'Mor'
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='block_name' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 40}px;'><a onmouseover=\\\"Tip(\'#{action.name}\')\\\" onmouseout = \\\"UnTip()\\\">#{action.name}<\\\/a><\\\/div>\";"
          when 'Set Accountcode'
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='block_name' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 40}px;'><a onmouseover=\\\"Tip(\'#{action.name}\')\\\" onmouseout = \\\"UnTip()\\\">#{action.name}:<\\\/a><\\\/div>\";"
            line_nr += 1
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='block_voice2' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 50}px;'>#{check_string_length(action.data1, max_text_lenght)}<\\\/div>\";"
          when 'Change CallerID (Number)'
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='change_callerid' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 40}px;'><a onmouseover=\\\"Tip(\'#{action.name}: #{action.data1}\')\\\" onmouseout = \\\"UnTip()\\\">#{action.name}:<\\\/a><\\\/div>\";"
            line_nr += 1
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='change_callerid2' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 50}px;'>#{check_string_length(action.data1, max_text_lenght)}<\\\/div>\";"
          when 'Random Play'
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='random_play_voice' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 40}px;'><a onmouseover=\\\"Tip(\'#{action.name}: #{action.data1}\')\\\" onmouseout = \\\"UnTip()\\\">#{action.name}:<\\\/a><\\\/div>\";"
            line_nr += 1
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='random_play_voice2' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 50}px;'>#{check_string_length(action.data1, max_text_lenght)}<\\\/div>\";"
          else
            content << "document.getElementById('#{text_div}').innerHTML+=\"<div id='block_name' style='position:absolute; white-space: nowrap; top:#{y + top_spacing + line_nr * line_height}px; left:#{x + 40}px;'><a onmouseover=\\\"Tip(\'#{action.name}: #{action.data1}\')\\\" onmouseout = \\\"UnTip()\\\">#{action.name}<\\\/a><\\\/div>\";"
        end
      end
    end

    if line_nr > 15 || !small.nil?
      if line_nr == 0
        box_height = 29
      else
        box_height = line_nr * 13
        if box_height > 280
          content = ["canvas.height = '#{box_height + 50}';"] + content
        end
      end

    end
    content << "#{context}.strokeRect(#{x + small_cell_width}, #{y}, #{box_width}, #{box_height});"
    content.join("\n")
  end

  def draw_block_icon(block, x, y, context, text_div)
    actions = block.ivr_actions
    extensions = block.ivr_extensions
    sumary_tool_tip = make_tooltip(block, actions, extensions)
    content = []
    content << 'var icon = new Image();'
    content << "icon.src = '#{Web_Dir}' + '/images/icons/view.png';"
    content << "document.getElementById('#{text_div}').innerHTML +=  \"<div id = 'block_name' style='position:absolute; font-weight: bold; top: #{y + 16}px; left: #{x - block.name.size * 2}px;' ><a href='#' onclick=\\\"new Ajax.Updater('edit_window', '#{Web_Dir}/ivr/refresh_edit_window?block_id=#{block.id}', {asynchronous:true, evalScripts:true}); return false;\\\"  onmouseover=\\\"Tip(\'#{sumary_tool_tip}\')\\\" onmouseout = \\\"UnTip()\\\">#{block.name}<\\\/a><\\\/div>\";"
    content << "icon.onload=#{context}.drawImage(icon, #{x} ,#{y});"
    content.join('')
  end

  def block_link(block)
    actions = block.ivr_actions
    extensions = block.ivr_extensions
    sumary_tool_tip = make_tooltip(block, actions, extensions).gsub("/", "\\/")
    content = link_to b_view + block.name,
                      'javascript:void(0);',
                      onclick: "new Ajax.Updater('edit_window', '#{Web_Dir}/ivr/refresh_edit_window', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');}, onLoading:function(request){Element.show('spinner');}, parameters:'block_id=' + #{block.id}})",
                      onmouseover: "Tip(\'#{sumary_tool_tip}\');", onmouseout: 'UnTip();'
    content
  end

  def get_invalid_ivr_extension(action)
    (action.data3.to_i != 0) ? Ivr.find(action.data3.to_i).name : ''
  end
# Generates selector and observer for <b>Delay</b> action.
# <tt>action</tt> - IvrAction.

  def generate_delay(action)
    code = [text_field_tag("action_#{action.id}", action.data1.to_s, 'class' => 'input', size: '10', maxlength: '10')]
    code << "<script type='text/javascript'>".html_safe
    code << "new Form.Element.EventObserver('action_#{action.id}', function(element, value) {new Ajax.Request('#{Web_Dir}/ivr/update_data1/#{action.id}', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');#{last_changed('action_' + action.id.to_s)}}, onLoading:function(request){Element.show('spinner');}, parameters:'data=' + encodeURIComponent(value)})});".html_safe
    code << '</script>'.html_safe
    code.join("\n").html_safe
  end

# Generates selector and observer for <b>Change voice</b> action.
# <tt>action</tt> - IvrAction.

  def generate_change_voice(action)
    voices = current_user.ivr_voices.all
    if !voices.empty?
      code = [select_tag(action.id, options_for_select(voices.map { |voice| [voice.voice.to_s, voice.voice.to_s] }, action.data1.to_s), id: "action_#{action.id}")]
      code << "<script type='text/javascript'>".html_safe
      code << "new Form.Element.EventObserver('action_#{action.id}', function(element, value) {new Ajax.Request('#{Web_Dir}/ivr/update_data1/#{action.id}', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');#{last_changed('action_' + action.id.to_s)}}, onLoading:function(request){Element.show('spinner');}, parameters:'data=' + encodeURIComponent(value)})});".html_safe
      code << '</script>'.html_safe
    else
      code = ["<b>#{_("No_Voices_To_Select_From")}</b>"]
    end
    code.join("\n").html_safe
  end

# Generates selector and observer for <b>Playback</b> action.
# <tt>action</tt> - IvrAction.
  def generate_playback(action)
    content_tag(:div, playback(action, 'playback_params'), id: "playback_params_#{action.id}")
  end

  def get_sound_files(action, default_option = [])
    sound_files = if action.data1.present?
                    current_user.ivr_sound_files
                    .joins('LEFT JOIN ivr_voices ON (ivr_voices.id = ivr_sound_files.ivr_voice_id)')
                    .where("ivr_voices.voice = '#{action.data1}'").all
                  else
                    []
                  end
    select_tag("sound_files_#{action.id}", options_for_select(default_option + sound_files.map { |file| [check_string_length(file.path.to_s, 30).to_s, file.path.to_s] }, action.data2.to_s), id: "action_sound_files_#{action.id}")
  end

  def get_voice(action, default_option = [])
    voice = current_user.ivr_voices.all
    select_tag(action.id, options_for_select(default_option + voice.map { |lan| [lan.voice.to_s, lan.voice.to_s] }, action.data1.to_s), {id: "action_#{action.id}"})
  end

  def update_sound(action, param_name)
    code = "<script type='text/javascript'>".html_safe
    code << "new Form.Element.EventObserver('action_#{action.id}', function(element, value) {new Ajax.Updater('#{param_name}_#{action.id}', '#{Web_Dir}/ivr/update_data1/#{action.id}', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');#{last_changed('action_' + action.id.to_s)}}, onLoading:function(request){Element.show('spinner');}, parameters:'data=' + encodeURIComponent(value)})});".html_safe
    code << "new Form.Element.EventObserver('action_sound_files_#{action.id}', function(element, value) {new Ajax.Request('#{Web_Dir}/ivr/update_data2/#{action.id}', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');#{last_changed('action_sound_files_' + action.id.to_s)}}, onLoading:function(request){Element.show('spinner');}, parameters:'data=' + encodeURIComponent(value)})});".html_safe
    code << '</script>'.html_safe
    code << hide_sound(action)
    code
  end

  def hide_sound(action)
    code = "<script type='text/javascript'>jQuery(document).ready(function($){ hide_sound(); ".html_safe
    code << "$('#action_#{action.id}').change(function() { hide_sound(); }); ".html_safe
    code << 'function hide_sound() {'.html_safe
    code << "if($('#action_#{action.id}').val() == '') { $('#action_sound_files_#{action.id}').hide(); } ".html_safe
    code << "else { $('#action_sound_files_#{action.id}').show(); }}".html_safe
    code << '});</script>'.html_safe
  end

  def playback(action, param_name)
    code = get_voice(action)
    code << get_sound_files(action)
    code << update_sound(action, param_name)
    code
  end

  def pbx_pool_select(action)
    code = "<br>#{_('pbx_pool')}: "
    code << select_tag(action.id, options_for_select(PbxPool.for_dropdown, action.data4.to_s), id: "ext_pbx_pool_#{action.id}")
    code << "<script type='text/javascript'>".html_safe
    code << "new Form.Element.EventObserver('ext_pbx_pool_#{action.id}', function(element, value) {new Ajax.Request('#{Web_Dir}/ivr/update_data1/#{action.id}', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');#{last_changed('ext_action_param_' + action.id.to_s)}}, onLoading:function(request){Element.show('spinner');}, parameters:'data=' + encodeURIComponent(value) + '&number=4'})});".html_safe
    code << '</script>'.html_safe
    code.html_safe
  end

  def generate_dial_extension(action)
    content_tag(:div, dial_extension(action, 'sound_prompt_params'), id: "sound_prompt_params_#{action.id}")
  end

  def dial_extension(action, param_name)
    code = "<div>#{_('prompt_sound_file')}: ".html_safe
    code << get_voice(action, [['', '']])
    code << get_sound_files(action, [['', '']])
    code << update_sound(action, param_name)
    code << '</div>'.html_safe
    code << "#{_('Invalid_extension_IVR')}: ".html_safe
    code << select_tag("invalid_ivr_#{action.id}", options_for_select(([['', '']] + Ivr.all.map { |ivr| [ivr.name, ivr.id] }), action.data3.to_s), id: "action_invalid_ivr_#{action.id}")
    code << "<script type='text/javascript'>".html_safe
    code << "new Form.Element.EventObserver('action_invalid_ivr_#{action.id}', function(element, value) {new Ajax.Request('#{Web_Dir}/ivr/update_data3/#{action.id}', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');#{last_changed('action_invalid_ivr_' + action.id.to_s)}}, onLoading:function(request){Element.show('spinner');}, parameters:'data=' + encodeURIComponent(value)})});".html_safe
    code << '</script>'.html_safe
    code << pbx_pool_select(action)
    code
  end

# Generates selector and observer for <b>Hangup</b> action.
# <tt>action</tt> - IvrAction.

  def generate_hangup(action)
    code = select_tag(action.id, options_for_select([['Busy', 'Busy'], ['Congestion', 'Congestion']], action.data1.to_s), :id => "action_#{action.id}")
    code << "<script type='text/javascript'>".html_safe
    code << "new Form.Element.EventObserver('action_#{action.id}', function(element, value) {new Ajax.Request('#{Web_Dir}/ivr/update_data1/#{action.id}', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');#{last_changed('action_' + action.id.to_s)}}, onLoading:function(request){Element.show('spinner');}, parameters:'data=' + encodeURIComponent(value)})});".html_safe
    code << '</script>'.html_safe
    code
  end

# Generates selector and observer for <b>Transfer To</b> action.
# <tt>action</tt> - IvrAction.
# TODO this method needs some rework. Splitting and refactoring selectors.

  def generate_transfer_to(action)
    content_tag(:div, transfer_to(action), id: "goto_params_#{action.id}")
  end

  def transfer_to(action)
    transfers = ['IVR', 'DID', 'Device', 'Block', 'Extension']
    code = ''
    if action.name == 'Conditional Transfer'
      conditions = [['CallerID is', 1]]
      code << "#{_('When')}: #{select_tag('condition_type_' + action.id.to_s, options_for_select(conditions, action.data4))} "
      code << text_field_tag("clid_param_#{action.id}", action.data5, class: 'input', maxlength: 255)
      code << '<script type="text/javascript">'
      code << "new Form.Element.EventObserver('condition_type_#{action.id}', function(element, value) {new Ajax.Request('#{Web_Dir}/ivr/update_data1/#{action.id}', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');#{last_changed('condition_type_' + action.id.to_s)}}, onLoading:function(request){Element.show('spinner');}, parameters:'data=' + encodeURIComponent(value) + '&number=4'})});"
      code << "new Form.Element.EventObserver('clid_param_#{action.id}', function(element, value) {new Ajax.Request('#{Web_Dir}/ivr/update_data1/#{action.id}', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');#{last_changed('clid_param_' + action.id.to_s)}}, onLoading:function(request){Element.show('spinner');}, parameters:'data=' + encodeURIComponent(value) + '&number=5'})});"
      code << "</script><br>#{_('Transfer_to')}: "
    end

    code << select_tag(action.id, options_for_select(transfers.map { |t| [t, t] }, action.data1.to_s), id: "action_#{action.id}")
    options = []

    case action.data1
    when 'DID'
      dids = current_user.load_dids(conditions: "status = 'active'", order: 'did')
      options = dids.map { |did| ["#{did.did} (#{did.status})", did.did.to_s] }
    when 'IVR'
      ivrs = current_user.ivrs.all
      options = ivrs.map { |ivr| [ivr.name.to_s, ivr.start_block_id.to_s] }
    when 'Block'
      action_block = action.ivr_block
      blocks = IvrBlock.where(ivr_id: action_block.ivr_id).all
      options = blocks.map { |block| [block.name.to_s, block.id.to_s] }
    when 'Device'
      sql = "SELECT devices.id as id, users.first_name as first_name, users.last_name as last_name,
      devices.device_type as dev_type, devices.name as dev_name, devices.extension as dev_extension
      FROM devices LEFT JOIN users ON (devices.user_id = users.id)
      LEFT JOIN ivr_actions ON (ivr_actions.data2 = devices.id)
      WHERE devices.user_id > -1 AND users.owner_id = #{current_user.id}
      AND (hide_from_user = 0 OR ivr_actions.data2 IS NOT NULL)
      ORDER BY first_name, last_name, dev_type, dev_name, dev_extension"

      devices = ActiveRecord::Base.connection.select_all(sql)
      options = devices.map { |d| ["#{nice_user_from_data(d['username'], d['first_name'], d['last_name'])} - #{device_info_from_data(d['dev_type'], d['dev_name'], d['dev_extension'])}", d['id'].to_s] }
    when 'Extension'
      options = PbxPool.for_dropdown
    end
# javascript parts are to make DID live search work same as other actions
    if action.data1 == 'DID'
      code += "<span style='position: relative;'><input title='DID live search' type='text' size='20' id='action_param_#{action.id}' name='action_param_#{action.id}' autocomplete='off' value='".html_safe + action.data2.to_s + "' />".html_safe
      code += "<table id='did_list_#{action.id}' name='did_list_#{action.id}' style='width: 130px;margin-left:79px;margin-top:0px;position:absolute;min-width:100px;border-width: 1px;border-image: initial;-webkit-box-shadow: rgba(0, 0, 0, 0.398438) 0px 2px 4px;box-shadow: rgba(0, 0, 0, 0.398438) 0px 2px 4px;background-clip: initial;background-color: rgb(255, 255, 255);background-position: initial initial;background-repeat: initial initial;'></table></span>".html_safe
      code += "<script type='text/javascript'>
        Event.observe($('action_param_#{action.id}'), 'click', function(){
            if ($('action_param_#{action.id}').value == '') {
                $('did_list_#{action.id}').innerHTML = '';
                #{remote_function(update: 'did_list_' + action.id.to_s, url: {controller: :locations, action: :get_did_map}, with: "'empty_click=true'").html_safe}
            }
            Event.observe($('action_param_#{action.id}'), 'keyup', function(){
                $('did_list_#{action.id}').innerHTML = '';
                #{remote_function(:update => 'did_list_' + action.id.to_s, url: {controller: :locations, action: :get_did_map}, with: "'filter=ivrs&did_livesearch='+$('action_param_#{action.id}').value").html_safe}
            });
            Event.observe($('did_list_#{action.id}'), 'mouseover', function(){
                var el = document.getElementById('did_list_#{action.id}').getElementsByTagName('td');
                for(var i=0;i<el.length;i++){
                    el[i].onclick=function(){
                        if (this.id != -2) {
                            document.getElementById('action_param_#{action.id}').value = this.innerHTML
                            #{remote_function(update: 'did_list_' + action.id.to_s, url: {controller: :locations, action: :get_did_map}, with: "'did_livesearch='").html_safe}
                        }
                    }
                    el[i].onmouseover=function(){
                        this.style.backgroundColor='#BBBBBB';
                    }
                    el[i].onmouseout=function(){
                      this.style.backgroundColor='rgb(255, 255, 255)';
                    }
                }
            });
        });
      </script>".html_safe
    elsif action.data1 == 'Extension'
      code += " #{text_field_tag("action_param_#{action.id}", action.data2.to_s, 'class' => 'input', maxlength: '255')}"
      code += "<br>#{_('pbx_pool')}: "
      code += select_tag(action.id, options_for_select(options, action.data3.to_s), {id: "ext_action_param_#{action.id}"})
    else
      code += select_tag(action.id, options_for_select(options, action.data2.to_s), {id: "action_param_#{action.id}"})
    end

    code += "<script type='text/javascript'>".html_safe
    code += "new Form.Element.EventObserver('action_#{action.id}', function(element, value) {new Ajax.Updater('goto_params_#{action.id}', '#{Web_Dir}/ivr/update_data1/#{action.id}', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');#{last_changed('action_' + action.id.to_s)}}, onLoading:function(request){Element.show('spinner');}, parameters:'data=' + encodeURIComponent(value)})});".html_safe
    code += '</script>'.html_safe

    if action.data1 == 'DID'
      code += "<script>Event.observe($('did_list_#{action.id}'), 'click', function(){
        new Ajax.Updater('action_param_#{action.id}', '#{Web_Dir}/ivr/update_data2/#{action.id}?data=' + $('action_param_#{action.id}').value.split(' ')[0], {
          method:'post',
          asynchronous:false,
          evalScripts:true,
          onComplete:function (request) {
              Element.hide('spinner');
              $('clock_commit').disabled = false
          },
          onLoading:function (request) {
              Element.show('spinner');
              $('clock_commit').disabled = true
          }});
        ;});</script>".html_safe
    elsif action.data1 == 'Extension'
      code += "<script type='text/javascript'>".html_safe
      code += "new Form.Element.EventObserver('action_param_#{action.id}', function(element, value) {new Ajax.Request('#{Web_Dir}/ivr/update_data2/#{action.id}', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');#{last_changed('action_param_' + action.id.to_s)}}, onLoading:function(request){Element.show('spinner');}, parameters:'data=' + encodeURIComponent(value)})});".html_safe
      code += "new Form.Element.EventObserver('ext_action_param_#{action.id}', function(element, value) {new Ajax.Request('#{Web_Dir}/ivr/update_data3/#{action.id}', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');#{last_changed('ext_action_param_' + action.id.to_s)}}, onLoading:function(request){Element.show('spinner');}, parameters:'data=' + encodeURIComponent(value)})});".html_safe
      code += '</script>'.html_safe
    else
      code += "<script type='text/javascript'>".html_safe
      code += "new Form.Element.EventObserver('action_param_#{action.id}', function(element, value) {new Ajax.Request('#{Web_Dir}/ivr/update_data2/#{action.id}', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');#{last_changed('action_param_' + action.id.to_s)}}, onLoading:function(request){Element.show('spinner');}, parameters:'data=' + encodeURIComponent(value)})});".html_safe
      code += '</script>'.html_safe
    end

    code.html_safe
  end

# Generates selector and observer for <b>Debug</b> action.
# <tt>action</tt> - IvrAction.

  def generate_debug(action)
    code = text_field_tag("action_#{action.id.to_s}", action.data1.to_s, 'class' => 'input', :size => '30', :maxlength => '255')
    code += "<script type='text/javascript'>".html_safe
    code += "new Form.Element.EventObserver('action_#{action.id.to_s}', function(element, value) {new Ajax.Request('#{Web_Dir}/ivr/update_data1/#{action.id.to_s}', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');#{last_changed('action_' + action.id.to_s)}}, onLoading:function(request){Element.show('spinner');}, parameters:'data=' + encodeURIComponent(value)})});".html_safe
    code += '</script>'.html_safe
    code.html_safe
  end

  def generate_action_log(action)
    code = text_field_tag("action_#{action.id.to_s}", action.data1.to_s , 'class' => 'input', :size => '30', :maxlength => '255' )
    code += "<script type='text/javascript'>".html_safe
    code += "new Form.Element.EventObserver('action_#{action.id.to_s}', function(element, value) {new Ajax.Request('#{Web_Dir}/ivr/update_data1/#{action.id.to_s}', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');#{last_changed('action_' + action.id.to_s)}}, onLoading:function(request){Element.show('spinner');}, parameters:'data=' + encodeURIComponent(value)})});".html_safe
    code += '</script>'.html_safe
    code.html_safe
  end

  def generate_set_accountcode(action)
    devices = current_user.load_users_devices({include: :user, conditions: "devices.user_id > -1"})
    code = select_tag(action.id, options_for_select(devices.map { |device| ["#{nice_user(device.user)} - #{nice_device_no_pic(device)}", device.id.to_s] }, action.data1.to_s), {:id => "action_#{action.id.to_s}"})
    code += "<script type='text/javascript'>".html_safe
    code += "new Form.Element.EventObserver('action_#{action.id.to_s}', function(element, value) {new Ajax.Request('#{Web_Dir}/ivr/update_data1/#{action.id.to_s}', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');#{last_changed('action_' + action.id.to_s)}}, onLoading:function(request){Element.show('spinner');}, parameters:'data=' + encodeURIComponent(value)})});".html_safe
    code += '</script>'.html_safe
    code.html_safe
  end

# Generates selector and observer for <b>Change CallerID (Number)</b> action.
# <tt>action</tt> - IvrAction.

  def generate_change_callerid(action)
    code = [text_field_tag("action_#{action.id.to_s}", action.data1.to_s, 'class' => 'input', :size => '15', :maxlength => '15')]
    code << "<script type='text/javascript'>".html_safe
    code << "new Form.Element.EventObserver('action_#{action.id.to_s}', function(element, value) {new Ajax.Request('#{Web_Dir}/ivr/update_data1/#{action.id.to_s}', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');#{last_changed('action_' + action.id.to_s)}}, onLoading:function(request){Element.show('spinner');}, parameters:'data=' + encodeURIComponent(value)})});".html_safe
    code << '</script>'.html_safe
    code.join("\n")
  end

# Generates selector and observer for <b>Random Play</b> action.
# <tt>action</tt> - IvrAction.

  def generate_random_play(action)
    voices = current_user.ivr_voices.all
    if voices.size > 0
      code = [select_tag(action.id, options_for_select(voices.map { |voice| [voice.voice.to_s, voice.voice.to_s] }, action.data1.to_s), {:id => "action_#{action.id.to_s}"})]
      code << "<script type='text/javascript'>".html_safe
      code << "new Form.Element.EventObserver('action_#{action.id.to_s}', function(element, value) {new Ajax.Request('#{Web_Dir}/ivr/update_data1/#{action.id.to_s}', {asynchronous:false, evalScripts:true, onComplete:function(request){Element.hide('spinner');#{last_changed('action_' + action.id.to_s)}}, onLoading:function(request){Element.show('spinner');}, parameters:'data=' + encodeURIComponent(value)})});".html_safe
      code << '</script>'.html_safe
    else
      code = ["<b>#{_("No_Voices_To_Select_From")}</b>"]
    end
    code.join("\n").html_safe
  end

  def generate_security_code(action)
    content_tag(:div, security_code(action), {id: "goto_params_#{action.id}"})
  end

  def security_code(action)
    action_id = action.id
    code = "#{_('Security_Code')}:&nbsp;"
    code << text_field_tag(
      "code_param_#{action_id}", action.data1 == 'undefined' ? '' : action.data1,
      class: 'input', maxlength: 10, style: 'margin-bottom:3px;'
    )

    code << "<br>#{_('Incorrect_Code_handler')}:&nbsp;"
    blocks = IvrBlock.where(ivr_id: action.ivr_block.ivr_id)
    code << select_tag(
      action_id, options_for_select(blocks.map { |block| [block.name, block.id] }, action.data2),
      id: "invalid_code_action_#{action_id}"
    )

    code << '<script type="text/javascript">'
    code << generate_observer(action_id, 'code_param_', 1)
    code << generate_observer(action_id, 'invalid_code_action_', 2)
    code << '</script>'

    code.html_safe
  end

  def generate_set_cid_name_prefix(action)
    action_id = action.id
    code = "#{_('CID_name_prefix')}:&nbsp;"
    code << text_field_tag(
      "cid_name_prefix_param_#{action_id}", action.data1 == 'undefined' ? '' : action.data1,
      class: 'input', maxlength: 10, style: 'margin-bottom:3px;'
    )
    code << '<script type="text/javascript">'
    code << generate_observer(action_id, 'cid_name_prefix_param_', 1)
    code << '</script>'
    code.html_safe
  end

# Shows proper data input/select fields for action.
#  +action+ - IvrAction

  def proper_params(action)
    return '<b>Error in command. Contact developers.</b>' if !action || action.class.to_s != 'IvrAction'
    case action.name.to_s
      when 'Delay'
        return generate_delay(action)
      when 'Change Voice'
        return generate_change_voice(action)
      when 'Playback'
        return generate_playback(action)
      when 'Hangup'
        return generate_hangup(action)
      when 'Transfer To'
        return generate_transfer_to(action)
      when 'Conditional Transfer'
        return generate_transfer_to(action)
      when 'Debug'
        return generate_debug(action)
      when 'Set Accountcode'
        return generate_set_accountcode(action)
      when 'Mor'
        return ''
      when 'Action log'
        return generate_action_log(action)
      when 'Change CallerID (Number)'
        return generate_change_callerid(action)
      when 'Random Play'
        return generate_random_play(action)
      when 'Security Code'
        return generate_security_code(action)
      when 'Dial Extension'
        return generate_dial_extension(action)
      when 'Set CID Name Prefix'
        return generate_set_cid_name_prefix(action)
      else
        return '<b>Unknown command. Contact developers.</b>'
    end
    ''
  end

  def generate_observer(action_id, tag_name, number)
    tag_name = "#{tag_name}#{action_id}"
    "new Form.Element.EventObserver(
      '#{tag_name}', function(element, value) {
        new Ajax.Request(
          '#{Web_Dir}/ivr/update_data1/#{action_id}',
          {
            asynchronous:false,
            evalScripts:true,
            onComplete: function(request) {
              Element.hide('spinner');
              #{last_changed(tag_name)}
            },
            onLoading: function (request) {
              Element.show('spinner');
            },
            parameters: 'data=' + encodeURIComponent(value) + '&number=#{number}'
          }
        )
      }
    );\n"
  end

# Clears all text in first text area in IVR edit window.

  def clear_text
    "document.getElementById('div_space').innerHTML = '';"
  end

# Clears all text in second text area in IVR edit window.

  def clear_text2
    "document.getElementById('div_space2').innerHTML = '';"
  end

# Checks lenght of the string and corrects string if it is to long.
# +string+ - String variable.
# +size+ - size sthing should be able to fit in.

  def check_string_length(string, size)
    if (size <= 3) && (string.to_s.size > size)
      return '...'
    end
    #size += 1
    if string.to_s.size > size
      string = string[0..size-4] + '...'
    end
    string
  end

  # kazkokia netvarkla kad neima is aplication_helper.rb
  # TODO isiaiskinti kodel neveikia normaliai

  def print_tech(tech)
    if tech
      tech = Confline.get_value('Change_dahdi_to') if tech.downcase == 'dahdi' and Confline.get_value('Change_dahdi').to_i == 1
    else
      tech = ''
    end
    tech
  end

# Shows select menu with possible action choises. If choise is invalidated by absence
# then this choise is disabled with message. Currently only "Playback" and "Change Voice"
# may be invalidated if there are no IvrVoice or IvrSoundFile objects.
#
# *Params*
#
# * +action+ - IvrAction that should be assigned with select field
# * +pos_actions+ - array of possible actions to chose from
# * +options+ - additional params. :sounds, :voices

  def pos_action_select(action, pos_actions = [], options = {})
    id = "change_action_#{action.id}"
    code = ["<select id ='#{id}' class='change_actions' name='#{action.id}' onclick='view_extension(this.value, #{action.id});'>"]
    pos_actions.each { |pos_action|
      case pos_action
        when 'Playback'
          unless options[:voices]
            code << "  <option disabled value= '#{pos_action}'>#{pos_action} - #{_('No_Ivr_Voices')}</option>"

          else
            unless options[:sounds]
              code << "  <option disabled value= '#{pos_action}'>#{pos_action} - #{_('No_Ivr_Sounds')}</option>"
            else
              code << "  <option value= '#{pos_action}' #{'selected' if action.name.to_s == pos_action.to_s}>#{pos_action}</option>"
            end
          end
        when 'Change Voice'
          unless options[:voices]
            code << "  <option disabled value= '#{pos_action}'>#{pos_action} - #{_('No_Ivr_Voices')}</option>"
          else
            code << "  <option value= '#{pos_action}' #{'selected' if action.name.to_s == pos_action.to_s}>#{pos_action}</option>"
          end
        else
          code << "  <option value= '#{pos_action}' #{'selected' if action.name.to_s == pos_action.to_s}>#{pos_action}</option>"
      end
    }
    code << '</select>'
    code << "<script type='text/javascript'>".html_safe
    code << "new Form.Element.EventObserver('#{id}', function(element, value) {
                        new Ajax.Updater('action_params_#{action.id.to_s}', '#{Web_Dir}/ivr/action_params/#{action.id.to_s}', {
                            asynchronous:false,
                            evalScripts:true,
                            onComplete:function(request){Element.hide('spinner');},
                            onLoading:function(request){Element.show('spinner');},
                            parameters:'action_name=' + encodeURIComponent(value)
                        })
                    });".html_safe
    code << '</script>'.html_safe
    code.join("\n").html_safe
  end

  def device_info_from_data(type, name, extension)
    "#{print_tech(type)} #{(type.to_s == "FAX" || name.to_s.length == 0) ? extension : name}"
  end

  def last_changed(element_id)
    "$('last_changed').value = '#{element_id}:' + $('#{element_id}').value".html_safe
  end
end

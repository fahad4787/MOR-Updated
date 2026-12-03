module PbxFunctionsHelper
  def nice_ext(ext)
    case ext['type']
      when 'device'
        "#{_('User_Device')}: " +
          link_to(nice_device(Device.find_by(id: ext['id'])), controller: :devices, action: :device_edit, id: ext['id'])
      when 'ringgroup'
        "#{_('Ring_Group')}: " +
          link_to(ext['name'], controller: :ringgroups, action: :edit, id: ext['data1'])
      when 'queue'
        "#{_('Queue')}: " +
          link_to(ext['name'], controller: :ast_queues, action: :edit, id: ext['data1'])
      when 'pbxfunction'
        "#{_('External_DID')}: " +
          link_to(ext['name'], controller: :functions, action: :pbx_function_edit, id: ext['id'])
      else
        ext['extension']
    end
  end

  def ext_edit_links(ext)
    case ext['type']
      when 'device'
        link_to b_edit, controller: :devices, action: :device_edit, id: ext['id']
      when 'ringgroup'
        link_to b_edit, controller: :ringgroups, action: :edit, id: ext['data1']
      when 'queue'
        link_to b_edit, controller: :ast_queues, action: :edit, id: ext['data1']
      when 'pbxfunction'
        link_to b_edit, controller: :functions, action: :pbx_function_edit, id: ext['id']
      else
        ''
    end
  end
end

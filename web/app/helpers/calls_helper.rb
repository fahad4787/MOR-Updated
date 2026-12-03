# Calls Helper
module CallsHelper
  def get_tariff_action(tariff)
    tariff.try(:purpose).to_s == 'user' ? :user_rates_list : :rates_list
  end

  def link_to_tariff(tariff)
    link_to(
      tariff.name + ' (' + tariff.purpose + ')',
      controller: :tariffs,
      action: get_tariff_action(tariff),
      id: tariff.id
    )
  end
end
require 'rails_helper'

describe ApplicationController do
  describe 'multilevel reseller' do
    FactoryBot.create(:confline)
    it 'is active' do
      expect(controller.instance_eval{ multi_level_reseller_active? }).to eq(true)
    end
  end
end

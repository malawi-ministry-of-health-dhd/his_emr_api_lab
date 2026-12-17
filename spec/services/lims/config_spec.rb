# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Lab::Lims::Config do
  let(:single_nlims_settings) do
    {
      'lims_api' => 'rest',
      'lims_host' => 'nlims.example',
      'lims_port' => 3009,
      'lims_username' => 'emr',
      'lims_password' => 'secret'
    }
  end

  def use_settings(settings)
    allow(described_class).to receive(:emr_api_application_settings).and_return(settings)
  end

  before do
    described_class.instance_variable_set(:@targets, nil)
    described_class.instance_variable_set(:@rest_api, nil)
  end

  after do
    described_class.instance_variable_set(:@targets, nil)
    described_class.instance_variable_set(:@rest_api, nil)
  end

  describe '.targets' do
    it 'uses the single NLIMS settings as the master target when lims_targets is missing' do
      use_settings(single_nlims_settings)

      expect(described_class.target_names).to eq(['master'])
      expect(described_class.target('master')).to include(host: 'nlims.example', port: 3009, username: 'emr',
                                                          password: 'secret', protocol: 'http')
    end

    it 'reads lims_targets, master first' do
      use_settings(
        'lims_api' => 'rest',
        'lims_targets' => {
          'lab' => { 'host' => '10.0.0.13', 'port' => 3009, 'username' => 'emr', 'password' => 'p1' },
          'master' => { 'protocol' => 'https', 'host' => 'nlims.example', 'port' => 443, 'username' => 'emr',
                        'password' => 'p2' }
        }
      )

      expect(described_class.target_names).to eq(%w[master lab])
      expect(described_class.target('lab')).to include(host: '10.0.0.13', protocol: 'http')
      expect(described_class.target('master')).to include(host: 'nlims.example', protocol: 'https')
    end

    it 'requires a target named master' do
      use_settings('lims_targets' => { 'lab' => { 'host' => 'h', 'port' => 1, 'username' => 'u', 'password' => 'p' } })

      expect { described_class.targets }.to raise_error(Lab::Lims::Config::InvalidConfig, /master/)
    end

    it 'requires host, port, username and password on each target' do
      use_settings('lims_targets' => {
                     'master' => { 'host' => 'h', 'port' => 1, 'username' => 'u', 'password' => 'p' },
                     'lab' => { 'host' => 'h', 'port' => 1, 'username' => 'u' }
                   })

      expect { described_class.targets }.to raise_error(Lab::Lims::Config::InvalidConfig, /lab is missing password/)
    end

    it 'rejects an unknown target name' do
      use_settings(single_nlims_settings)

      expect { described_class.target('lab') }.to raise_error(Lab::Lims::Config::ConfigNotFound)
    end
  end
end

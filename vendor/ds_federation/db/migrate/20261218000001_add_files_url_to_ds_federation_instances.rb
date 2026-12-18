# frozen_string_literal: true

# Adresse de l'API des fichiers d'une instance partenaire, annoncée à l'appairage (0.14.0) :
# derrière une passerelle WSO2, elle n'est plus sur l'hôte de son api_url.
class AddFilesUrlToDsFederationInstances < ActiveRecord::Migration[7.1]
  def change
    add_column :ds_federation_instances, :files_url, :string
  end
end

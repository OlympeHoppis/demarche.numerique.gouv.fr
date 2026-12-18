# frozen_string_literal: true

# Adresse de l'API des fichiers d'une instance partenaire, annoncée à l'appairage (0.14.0) :
# derrière une passerelle WSO2, elle n'est plus sur l'hôte de son api_url.
#
# Démarches Numériques déclare l'acronyme URL : il cherche AddFilesURLToDsFederationInstances, une application
# Rails sans cet acronyme cherche AddFilesUrlToDsFederationInstances. Les deux noms désignent la même migration.
class AddFilesURLToDsFederationInstances < ActiveRecord::Migration[7.1]
  def change
    add_column :ds_federation_instances, :files_url, :string
  end
end

AddFilesUrlToDsFederationInstances = AddFilesURLToDsFederationInstances

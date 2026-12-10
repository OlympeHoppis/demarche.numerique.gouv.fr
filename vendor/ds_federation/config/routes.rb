# frozen_string_literal: true

DsFederation::Engine.routes.draw do
  scope module: :remote, defaults: { format: :json } do
    get "instance", to: "instances#show"
    post "ping", to: "pings#create"
    post "shared_procedures", to: "shared_procedures#create"
    get "blobs/:signed_id", to: "blobs#show", constraints: { signed_id: /[^\/]+/ }
    get "shared_procedures/:shared_id/events", to: "events#index", as: :shared_procedure_events
    post "shared_procedures/:shared_id/events", to: "events#create"
  end
end

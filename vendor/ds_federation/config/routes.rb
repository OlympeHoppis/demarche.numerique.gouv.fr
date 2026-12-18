# frozen_string_literal: true

DsFederation::Engine.routes.draw do
  scope module: :remote, defaults: { format: :json } do
    get "instance", to: "instances#show"
    get "health", to: "health#show"
    post "ping", to: "pings#create"
    post "shared_procedures", to: "shared_procedures#create"
    get "shared_procedures/:shared_id", to: "shared_procedures#show", as: :shared_procedure
    get "shared_procedures/:shared_id/events", to: "events#index", as: :shared_procedure_events
    post "shared_procedures/:shared_id/events", to: "events#create"
  end
end

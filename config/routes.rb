Rails.application.routes.draw do
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Health check
  get "up" => "rails/health#show", as: :rails_health_check

  # Root
  root to: "vector_stores#index"

  resources :vector_stores do
    member do
      get :search
    end
    resources :documents, only: [ :new, :create, :show ] do
      post :retry, on: :member
      post :refresh, on: :member
    end
  end

  resources :chunks, only: [ :show ]
end

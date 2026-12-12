class Cookbook < ApplicationRecord
  has_many :books,    dependent: :destroy
  has_many :imports,  dependent: :destroy
  has_many :recipes,  dependent: :destroy
  has_many :sections, dependent: :destroy
  has_many :users,    dependent: :destroy

  has_many :cooks, through: :recipes

  def to_param
    param
  end
end

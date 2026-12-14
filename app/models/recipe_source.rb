class RecipeSource < ApplicationRecord
  belongs_to :project
  belongs_to :tank, optional: true

  include ProjectScoped
  validates_same_project :tank

  has_many :recipe_ingredients, dependent: :destroy
  has_many :recipes, through: :recipe_ingredients

  validates :name, presence: true, uniqueness: { scope: :project_id }

  scope :pinned, -> { where(pinned: true) }

  def to_s
    name
  end
end

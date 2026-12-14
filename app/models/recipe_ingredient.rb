class RecipeIngredient < ApplicationRecord
  belongs_to :recipe, inverse_of: :recipe_ingredients
  belongs_to :recipe_source

  validates :recipe_source_id, uniqueness: { scope: :recipe_id }
  validate :recipe_source_in_recipe_project

  def to_s
    "#{recipe_source} #{amount} #{units}".strip
  end

  private

  # A recipe can only list sources from its own project (nested attributes accept raw
  # recipe_source_ids from the form).
  def recipe_source_in_recipe_project
    if recipe && recipe_source && recipe.project_id && recipe_source.project_id != recipe.project_id
      errors.add(:recipe_source, :different_project)
    end
  end
end

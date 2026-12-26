class PlantPhotosController < ApplicationController
  before_action :authenticate, :ensure_project
  before_action :set_plant
  before_action :set_photo, only: %i[edit update destroy]
  before_action :authorize_editor

  def new
    @photo = @plant.plant_photos.new(taken_on: Time.zone.today)
  end

  def create
    @photo = @plant.plant_photos.new(photo_params)
    if @photo.save
      @plant.use_photo_as_main!(@photo) if params[:use_as_main] == "1"
      dest = params[:return_to] == "plants" ? plants_path : plant_path(@plant)
      redirect_to dest, notice: t('plants.photos.added', name: @plant.name)
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    if @photo.update(photo_params.except(:picture))
      @plant.use_photo_as_main!(@photo) if params[:use_as_main] == "1"
      redirect_to plant_path(@plant), notice: t('plants.photos.updated')
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @plant.remove_photo!(@photo)
    redirect_to plant_path(@plant), notice: t('plants.photos.deleted'), status: :see_other
  end

  private

  def set_plant
    @plant = current_project.plants.find(params[:plant_id])
  end

  def set_photo
    @photo = @plant.plant_photos.find(params[:id])
  end

  def photo_params
    params.require(:plant_photo).permit(:picture, :taken_on, :milestone, :notes)
  end
end

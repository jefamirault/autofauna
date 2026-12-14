# Multi-tenant guard for records that belong to a project and also point at other
# project-owned records (a sensor's zone, a tank's location, a batch's recipe…).
#
#   validates_same_project :zone, :sensor_type
#
# Each named association, when set, must belong to the record's own project. This is
# the model-level backstop for the "mass-assignment of associations must filter to
# the project" invariant: controllers and any future API path that assign a raw
# `*_id` can't attach another tenant's record, whatever the params say.
module ProjectScoped
  extend ActiveSupport::Concern

  class_methods do
    def validates_same_project(*associations)
      associations.each do |association|
        validate do
          other = public_send(association)
          if other && project_id && other.project_id != project_id
            errors.add(association, :different_project)
          end
        end
      end
    end
  end
end

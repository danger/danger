# frozen_string_literal: true

class String
  # @return [String] the plural form of self determined by count
  def danger_pluralize(count)
    "#{count} #{self}#{'s' unless count == 1}"
  end

  # @return [String] converts to underscored, lowercase form
  def danger_underscore
    self.gsub(/::/, "/").
      gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2').
      gsub(/([a-z\d])([A-Z])/, '\1_\2').
      tr("-", "_").
      downcase
  end

  # @return [String] truncates string with ellipsis when exceeding the limit
  def danger_truncate(limit)
    length > limit ? "#{self[0...limit]}..." : self
  end

  # @return [Boolean] whether self is `true`, `1`, `yes` or `y`, ignoring case and surrounding whitespace
  def danger_truthy?
    %w(true 1 yes y).include?(strip.downcase)
  end
end

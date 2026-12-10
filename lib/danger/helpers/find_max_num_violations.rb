# frozen_string_literal: true

# Find max_num_violations in lib/danger/comment_generators/github.md.erb.
class FindMaxNumViolations
  # Save ~ 5000 for contents other than violations to avoid exceeded 65536 max comment length limit.
  LIMIT = 60_000
  # ~ the size of the HTML that wraps a violation message.
  WRAPPER_LENGTH = 80
  # ~ the size of the HTML that wraps a resolved (crossed out) violation message.
  RESOLVED_WRAPPER_LENGTH = 110

  # @return [Integer] the length of the violations that fit, after {#call}
  attr_reader :length

  # @param [Array<Violation>] violations
  # @param [Integer] limit the length available, shared by all the tables and markdowns of a comment
  def initialize(violations, limit: LIMIT)
    @violations = violations
    @limit = limit
    @length = 0
  end

  def call
    @length = 0
    num_of_violations_allowed = 0

    violations.each do |violation|
      message_length = violation.message.length + WRAPPER_LENGTH

      break unless length + message_length < limit

      @length += message_length
      num_of_violations_allowed += 1
    end

    num_of_violations_allowed
  end

  private

  attr_reader :violations, :limit
end

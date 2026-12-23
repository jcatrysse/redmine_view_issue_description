# frozen_string_literal: true

module RedmineViewIssueDescription
  module Overrides
    module AgileCardOverride
      # redmine_agile can show the last image of an issue on its card: not when
      # the user does not get the attachments of that issue, the card would keep
      # an empty frame. Without redmine_agile the view does not exist and the
      # override does nothing.
      Deface::Override.new(
        virtual_path: 'agile_boards/_issue_card',
        name: 'agile_card_thumbnail_follows_attachments',
        insert_after: "erb[silent]:contains('image = issue.attachments')",
        text: '<% image = nil unless image && issue.attachments_visible? %>'
      )
    end
  end
end

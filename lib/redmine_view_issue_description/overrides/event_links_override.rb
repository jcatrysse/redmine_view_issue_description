# frozen_string_literal: true

module RedmineViewIssueDescription
  module Overrides
    # The activity and the search results link each event to its page; an update or
    # an issue the user may not open keeps its title, without the link. The span
    # keeps the spaces around a highlighted word: the line is a flex box.
    module EventLinksOverride
      Deface::Override.new(
        virtual_path: 'activities/_activities',
        name: 'activity_links_only_to_openable_issues',
        replace: "erb[loud]:contains('e.event_url')",
        text: '<%= link_to_if(vid_event_openable?(e), format_activity_title(e.event_title), e.event_url) ' \
              '{ |title| content_tag(:span, title) } %>'
      )

      Deface::Override.new(
        virtual_path: 'search/index',
        name: 'search_links_only_to_openable_issues',
        replace: "erb[loud]:contains('e.event_url')",
        text: '<%= link_to_if(vid_event_openable?(e), highlight_tokens(e.event_title.truncate(255), @tokens), ' \
              'e.event_url) { |title| content_tag(:span, title) } %>'
      )
    end
  end
end

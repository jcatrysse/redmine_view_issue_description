# frozen_string_literal: true

module RedmineViewIssueDescription
  module Patches
    # Atom feeds: an entry of an issue the user may not open has no link to it. Its
    # id stays, readers use that to recognise the entry.
    module FeedLinksPatch
      FEED_LINK_RE = %r{^ *<link rel="alternate" href="([^"]*)"/>\n}
      private_constant :FEED_LINK_RE

      private

      # The feeds of ApplicationController#render_feed: issues, activity and so on.
      def render_feed(items, options = {})
        super
        refused = @items.reject { |item| helpers.send(:vid_event_openable?, item) }
        vid_remove_feed_links(refused.map { |item| url_for(item.event_url(only_path: false)) })
      end

      def vid_remove_feed_links(urls)
        return if urls.empty?

        response.body = response.body.gsub(FEED_LINK_RE) { |link| urls.include?(CGI.unescapeHTML($1)) ? '' : link }
      end
    end

    # The changes feed (/issues/changes.atom) has a view of its own.
    module ChangesFeedLinksPatch
      def index
        super
        issues = @journals.to_a.map(&:issue).uniq
        vid_remove_feed_links(issues.reject { |issue| helpers.send(:vid_issue_openable?, issue) }.map { |issue| issue_url(issue) })
      end
    end
  end
end

ApplicationController.prepend(RedmineViewIssueDescription::Patches::FeedLinksPatch)
JournalsController.prepend(RedmineViewIssueDescription::Patches::ChangesFeedLinksPatch)

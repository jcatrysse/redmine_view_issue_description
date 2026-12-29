# frozen_string_literal: true

require_dependency 'issue'
require_dependency 'journal'

module RedmineViewIssueDescription
  module Patches
    # Redmine's find_events takes one author. With options[:author_ids] it gives
    # the events of several people at once: the same query, visibility included,
    # on fewer rows. Prepended before the patches that hide descriptions and
    # notes, so those see the result and this filter does not reach their queries.
    module ActivityAuthorsPatch
      def find_events_takes_author_ids?
        true
      end

      def find_events(event_type, user, from, to, options)
        return super unless options[:author_ids]

        author_key = activity_provider_options[event_type][:author_key]
        where(author_key => options[:author_ids]).scoping do
          super(event_type, user, from, to, options.except(:author_ids))
        end
      end
    end
  end
end

[Issue, Journal].each do |model|
  unless model.singleton_class.ancestors.include?(RedmineViewIssueDescription::Patches::ActivityAuthorsPatch)
    model.singleton_class.prepend(RedmineViewIssueDescription::Patches::ActivityAuthorsPatch)
  end
end

# frozen_string_literal: true

require_dependency 'journal'
require_dependency 'mail_handler'

module RedmineViewIssueDescription
  module Patches
    # Redmine adds the writer of a change or a note as a watcher, and the sender of a
    # reply by mail who is in its To or Cc. As WatchersController does here, that is
    # left out when the writer may not open the issue.
    module AutoWatcherPatch
      module JournalPatch
        # The attributes that decide who may open an issue
        ACCESS_ATTRIBUTES = %w[project_id tracker_id assigned_to_id is_private].freeze

        private

        def valid_watcher_with_vid?(user)
          valid_watcher_without_vid?(user) &&
            (!journalized.is_a?(Issue) || journalized.detail_access_granted?(user) || vid_openable_before?(user))
        end

        # The change itself can take the issue away from its writer, who assigns it to
        # somebody else for instance: they could open it, and keep following it.
        def vid_openable_before?(user)
          old_values = details.select { |d| d.property == 'attr' && ACCESS_ATTRIBUTES.include?(d.prop_key) }
          return false if old_values.empty?

          before = Issue.find(journalized.id)
          old_values.each { |detail| before[detail.prop_key] = detail.old_value }
          before.detail_access_granted?(user)
        end
      end

      module MailHandlerPatch
        private

        def add_watchers_with_vid(obj)
          refused = obj.is_a?(Issue) && obj.persisted? && obj.watcher_user_ids.exclude?(user.id) &&
                    !Issue.find(obj.id).detail_access_granted?(user)
          add_watchers_without_vid(obj)
          obj.remove_watcher(user) if refused
        end
      end

      module HelpdeskMailRecipientPatch
        private

        def addable_email_watcher_with_vid?(issue, user)
          addable_email_watcher_without_vid?(issue, user) &&
            (issue.new_record? || user != container.from_user || issue.detail_access_granted?(user))
        end
      end
    end
  end
end

if Journal.private_method_defined?(:valid_watcher?)
  Journal.include(RedmineViewIssueDescription::Patches::AutoWatcherPatch::JournalPatch)
  RedmineViewIssueDescription::PrependChain.wrap(Journal, :JournalValidWatcher, :valid_watcher?,
                                                 with: :valid_watcher_with_vid?, without: :valid_watcher_without_vid?)
end
MailHandler.include(RedmineViewIssueDescription::Patches::AutoWatcherPatch::MailHandlerPatch)
RedmineViewIssueDescription::PrependChain.wrap(MailHandler, :MailHandlerAddWatchers, :add_watchers,
                                               with: :add_watchers_with_vid, without: :add_watchers_without_vid)
if defined?(HelpdeskMailRecipient) && HelpdeskMailRecipient.private_method_defined?(:addable_email_watcher?)
  HelpdeskMailRecipient.include(RedmineViewIssueDescription::Patches::AutoWatcherPatch::HelpdeskMailRecipientPatch)
  RedmineViewIssueDescription::PrependChain.wrap(HelpdeskMailRecipient, :HelpdeskAddableEmailWatcher, :addable_email_watcher?,
                                                 with: :addable_email_watcher_with_vid?,
                                                 without: :addable_email_watcher_without_vid?)
end

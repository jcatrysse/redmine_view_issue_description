# frozen_string_literal: true
require_dependency 'issue'

module RedmineViewIssueDescription
  module Patches
    # Attachments follow the issue page: whoever may not open the issue does not
    # get, change or delete its attachments either. Core asks the container of an
    # attachment on every route (page, download, thumbnail, zip, edit, REST API),
    # and a journal asks its issue. The stored emails of redmine_contacts_helpdesk
    # hang on the ticket or the reply, which lead to the same issue.
    module AttachmentAccessPatch
      def attachments_visible?(user = User.current)
        super && vid_attachments_issue.detail_access_granted?(user)
      end

      def attachments_editable?(user = User.current)
        super && vid_attachments_issue.detail_access_granted?(user)
      end

      def attachments_deletable?(user = User.current)
        super && vid_attachments_issue.detail_access_granted?(user)
      end

      private

      def vid_attachments_issue
        return self if is_a?(Issue)

        respond_to?(:journal) ? journal.issue : issue
      end
    end
  end
end

containers = [Issue]
containers += [HelpdeskTicket, JournalMessage] if defined?(HelpdeskTicket) && defined?(JournalMessage)
containers.each do |container|
  next if container.ancestors.include?(RedmineViewIssueDescription::Patches::AttachmentAccessPatch)

  container.prepend(RedmineViewIssueDescription::Patches::AttachmentAccessPatch)
end

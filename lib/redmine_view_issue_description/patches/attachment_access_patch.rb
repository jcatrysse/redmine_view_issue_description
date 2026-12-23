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

      # The issue whose page decides on the attachments of this record.
      def vid_attachments_issue
        return self if is_a?(Issue)

        respond_to?(:journal) ? journal.issue : issue
      end
    end

    # redmine_xapian makes attachments searchable (core does not) and links each
    # result to its file: leave out the files of an issue the user may not open.
    module AttachmentSearchPatch
      # What to load per container type to reach the issue without a query per file.
      ISSUE_PATHS = {
        'Issue' => :container,
        'HelpdeskTicket' => { container: :issue },
        'JournalMessage' => { container: { journal: :issue } }
      }.freeze

      def search_result_ranks_and_ids(tokens, user = User.current, projects = nil, options = {})
        ranks_and_ids = super
        return ranks_and_ids if ranks_and_ids.empty? || user.admin?

        attachments = ISSUE_PATHS.flat_map do |type, path|
          where(id: ranks_and_ids.map(&:last), container_type: type).preload(path).to_a
        end
        issues = attachments.to_h { |attachment| [attachment.id, attachment.container&.vid_attachments_issue] }
        openable = Issue.vid_openable_ids(issues.values.compact.uniq, user).to_set
        ranks_and_ids.reject { |_, id| issues.key?(id) && !openable.include?(issues[id]&.id) }
      end
    end
  end
end

containers = [Issue]
containers += [HelpdeskTicket, JournalMessage] if defined?(HelpdeskTicket) && defined?(JournalMessage)
containers.each do |container|
  next if container <= RedmineViewIssueDescription::Patches::AttachmentAccessPatch

  container.prepend(RedmineViewIssueDescription::Patches::AttachmentAccessPatch)
end

if Attachment.respond_to?(:search_result_ranks_and_ids) &&
   !Attachment.singleton_class.ancestors.include?(RedmineViewIssueDescription::Patches::AttachmentSearchPatch)
  Attachment.singleton_class.prepend(RedmineViewIssueDescription::Patches::AttachmentSearchPatch)
end

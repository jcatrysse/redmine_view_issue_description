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
      def search_result_ranks_and_ids(tokens, user = User.current, projects = nil, options = {})
        ranks_and_ids = super
        return ranks_and_ids if ranks_and_ids.empty? || user.admin?

        closed = vid_closed_ids(ranks_and_ids.map(&:last), user).to_set
        ranks_and_ids.reject { |_, id| closed.include?(id) }
      end

      private

      # Which of these attachments hang on an issue, a ticket or a reply that the user
      # may not open. Decided in the database: a search can find thousands.
      def vid_closed_ids(ids, user)
        issue_ids = { 'Issue' => 'container_id' }
        if defined?(HelpdeskTicket) && defined?(JournalMessage)
          issue_ids['HelpdeskTicket'] =
            "(SELECT issue_id FROM #{HelpdeskTicket.table_name} WHERE id = #{table_name}.container_id)"
          issue_ids['JournalMessage'] =
            "(SELECT journalized_id FROM #{Journal.table_name} WHERE id = " \
              "(SELECT journal_id FROM #{JournalMessage.table_name} WHERE id = #{table_name}.container_id))"
        end
        issue_id = issue_ids.map { |type, id| "WHEN '#{type}' THEN #{id}" }.join(' ')

        where("#{table_name}.id IN (?)", ids)
          .where(container_type: %w[Issue HelpdeskTicket JournalMessage])
          .joins("LEFT JOIN #{Issue.table_name} ON #{Issue.table_name}.id = CASE container_type #{issue_id} END")
          .joins("LEFT JOIN #{Project.table_name} ON #{Project.table_name}.id = #{Issue.table_name}.project_id")
          .where("(#{Issue.vid_openable_condition(user)}) IS NOT TRUE").pluck(:id)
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

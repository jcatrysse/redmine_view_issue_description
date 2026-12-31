# frozen_string_literal: true

module RedmineViewIssueDescription
  module Patches
    module IssuesControllerPatch
      module InstanceMethods
        def show_with_vid
          unless vid_description_access?
            render_403
            return
          end

          show_without_vid
        end

        def edit_with_vid
          unless vid_description_access?
            render_403
            return
          end

          edit_without_vid
        end

        def update_with_vid
          unless vid_description_access?
            render_403
            return
          end

          update_without_vid
        end

        private

        # before_action on show, edit, update and issue_tab (after core's find_issue). A refusal
        # here halts the chain, so the action and every after_action of core and other
        # plugins are skipped: helpdesk's flash_helpdesk raised a 500 on a refused
        # update when the refusal happened inside the action.
        def vid_authorize_issue_detail
          render_403 unless vid_description_access?
        end

        # before_action on new and create, after core's build_new_issue_from_params.
        # Copying an issue fills the new issue with its description, so a source
        # the user may not open is refused, as its page is.
        def vid_authorize_copy
          render_403 if @copy_from && !@copy_from.detail_access_granted?(User.current)
        end

        # before_action on bulk_update (context menu, bulk edit and bulk copy), after
        # core's find_issues. The assignee may always open an issue, so assigning an
        # issue the user may not open to themselves (or to a group of theirs) would
        # open it; that one change is refused, as the edit form is.
        def vid_authorize_self_assignment
          assignee_id = params[:issue].respond_to?(:[]) ? params[:issue][:assigned_to_id].to_s : ''
          return if assignee_id.blank? || assignee_id == 'none'

          user = User.current
          # 'me' is the current user in core's update and new; treat it alike here.
          assignee = assignee_id == 'me' ? user : Principal.find_by(id: assignee_id.to_i)
          return unless assignee && user.is_or_belongs_to?(assignee)

          render_403 if @issues.any? { |issue| !issue.detail_access_granted?(user) }
        end

        # before_action on bulk_update, after the check above. A tracker, a project or
        # the private flag can open an issue as well: the change is tried on a record
        # that is not saved, and refused when the user may open that one but not the
        # issue as it is. A copy is refused as in vid_authorize_copy.
        def vid_authorize_opening_change
          user = User.current
          closed = @issues.reject { |issue| issue.detail_access_granted?(user) }
          return if closed.empty?
          return render_403 if params[:copy].present?
          return unless params[:issue].respond_to?(:slice)

          attributes = parse_params_for_bulk_update(
            params[:issue].slice(:project_id, :tracker_id, :status_id, :assigned_to_id, :is_private)
          )
          opened = Issue.where(id: closed.map(&:id)).any? do |issue|
            issue.safe_attributes = attributes
            issue.detail_access_granted?(user)
          end
          render_403 if opened
        end

        # Previous and Next on the issue page follow the last issue list; one that leads
        # to an issue the user may not open is shown without its link, as at either end.
        def retrieve_previous_and_next_issue_ids_with_vid
          retrieve_previous_and_next_issue_ids_without_vid
          ids = [@prev_issue_id, @next_issue_id].compact
          return if ids.empty? || User.current.admin?

          openable = Issue.vid_openable_ids(Issue.where(id: ids).to_a, User.current)
          @prev_issue_id = nil unless openable.include?(@prev_issue_id)
          @next_issue_id = nil unless openable.include?(@next_issue_id)
        end

        # Returns true when the current user may access the issue description/detail page.
        # Paths to access:
        #   1. Global admin
        #   2. Assignee of the issue (intentional UX bypass — assignees must be able to work)
        #   3. Watcher with view_watched_issues permission (tracker-scoped)
        #   4. Explicit view_issue_description grant (tracker-scoped, respects issues_visibility)
        def vid_description_access?
          user = User.current
          user.admin? ||
            (!@issue.assigned_to.nil? && user.is_or_belongs_to?(@issue.assigned_to)) ||
            @issue.watcher_access_granted?(user) ||
            @issue.description_access_granted?(user)
        end

        # ── Custom API section injection ─────────────────────────────────────
        # Injects changesets_new and helpdesk_ticket sections into the API
        # response rendered by Redmine core.  This avoids maintaining a full
        # copy of the core issues/show.api.rsb template.
        #
        # Supported include parameters:
        #   changesets_new   - changeset data with repository info
        #   helpdesk_ticket  - helpdesk ticket data (requires access)
        #   journal_messages - journal messages (also triggers helpdesk_ticket)

        def inject_vid_api_sections
          return unless api_request? && response.successful?
          return unless @issue

          has_changesets_new   = vid_include_param?('changesets_new')
          has_journal_messages = vid_include_param?('journal_messages')
          has_helpdesk         = vid_include_param?('helpdesk_ticket')
          return unless has_changesets_new || has_journal_messages || has_helpdesk

          content_type = response.content_type.to_s
          if content_type.include?('json')
            vid_inject_json(has_changesets_new, has_journal_messages, has_helpdesk)
          elsif content_type.include?('xml')
            vid_inject_xml(has_changesets_new, has_journal_messages, has_helpdesk)
          end
        rescue StandardError => e
          logger.warn("[redmine_view_issue_description] Failed to inject API sections: #{e.message}")
        end

        def vid_include_param?(key)
          includes = params[:include]
          if includes.is_a?(Array)
            includes.map(&:to_s).include?(key)
          else
            includes.to_s.split(',').map(&:strip).include?(key)
          end
        end

        def include_changesets_new?
          vid_include_param?('changesets_new')
        end

        def include_journal_messages?
          vid_include_param?('journal_messages')
        end

        # ── Helpdesk access (S1) ─────────────────────────────────────────────
        # Requires BOTH view_helpdesk_tickets AND view_issue_description.
        # Admin bypasses all checks.

        def vid_helpdesk_access?
          return false unless @issue.respond_to?(:helpdesk_ticket) && @issue.helpdesk_ticket
          return true if User.current.admin?

          User.current.allowed_to?(:view_helpdesk_tickets, @issue.project) &&
            @issue.description_access_granted?(User.current)
        end

        # The rule of redmine_contacts_helpdesk for its own API, also for versions of it
        # without that method: redmine_issue_field_visibility hides core fields per
        # role, and the source email of a ticket holds the description too.
        def vid_ticket_description_hidden?
          return @issue.helpdesk_description_hidden? if @issue.respond_to?(:helpdesk_description_hidden?)

          defined?(::RedmineIssueFieldVisibility) &&
            ::RedmineIssueFieldVisibility.hidden_core_fields(User.current, @issue.project).include?('description')
        end

        # ── JSON injection ───────────────────────────────────────────────────

        def vid_inject_json(has_changesets_new, has_journal_messages, has_helpdesk)
          data = JSON.parse(response.body)
          issue_data = data['issue']
          return unless issue_data

          issue_data['changesets_new'] = vid_changesets_new_list if has_changesets_new
          issue_data['helpdesk_ticket'] = vid_helpdesk_hash if (has_helpdesk || has_journal_messages) && vid_helpdesk_access?

          response.body = data.to_json
        end

        def vid_changesets_new_list
          @issue.changesets.visible.map do |cs|
            entry = {
              'revision' => cs.revision,
              'comments' => cs.comments,
              'committed_on' => cs.committed_on
            }
            entry['user'] = { 'id' => cs.user_id, 'name' => cs.user.name } if cs.user
            if cs.repository
              entry['repository'] = {
                'id' => cs.repository.id,
                'identifier' => cs.repository.identifier.to_s,
                'name' => cs.repository.name.to_s
              }
            end
            entry
          end
        end

        def vid_helpdesk_hash
          ticket = @issue.helpdesk_ticket
          data = {
            'id' => ticket.issue.id,
            'from_address' => ticket.from_address,
            'to_address' => ticket.to_address || '',
            'cc_address' => ticket.cc_address,
            'message_id' => ticket.message_id,
            'ticket_date' => vid_format_date(ticket.ticket_date),
            'content' => (ticket.issue.description unless vid_ticket_description_hidden?),
            'source' => ticket.ticket_source_name,
            'is_incoming' => ticket.is_incoming,
            'reaction_time' => ticket.reaction_time || '',
            'first_response_time' => ticket.first_response_time || '',
            'resolve_time' => ticket.resolve_time || '',
            'last_agent_response_at' => vid_format_date(ticket.last_agent_response_at) || '',
            'last_customer_response_at' => vid_format_date(ticket.last_customer_response_at) || '',
            'vote' => ticket.vote,
            'vote_comment' => ticket.vote_comment
          }

          contact = vid_ticket_contact(ticket)
          if contact.present?
            data['contact'] = { 'id' => ticket.contact_id, 'name' => contact.name }
          end

          if ticket.message_file.present? && !vid_ticket_description_hidden?
            data['message_file'] = vid_attachment_hash(ticket.message_file)
          end

          if vid_include_param?('journal_messages')
            data['journal_messages'] = vid_readable_messages(ticket).map { |jm| vid_journal_message_hash(jm) }
          end

          if vid_include_param?('journals')
            data['journals'] = vid_readable_journals(ticket).map do |j|
              { 'id' => j.id, 'notes' => j.notes, 'created_on' => j.created_on }
            end
          end

          data
        end

        # Private notes as in Issue#visible_journals_with_index: only for their
        # author and for who has view_private_notes.
        def vid_readable_journals(ticket)
          journals = ticket.journals.to_a
          return journals if User.current.allowed_to?(:view_private_notes, @issue.project)

          journals.select { |j| !j.private_notes? || j.user_id == User.current.id }
        end

        def vid_readable_messages(ticket)
          readable_ids = vid_readable_journals(ticket).map(&:id)
          ticket.issue.journal_messages.select { |jm| readable_ids.include?(jm.journal_id) }
        end

        # Helpdesk 4.3 renamed HelpdeskTicket#customer to #contact; older
        # releases only have #customer.
        def vid_ticket_contact(ticket)
          ticket.respond_to?(:contact) ? ticket.contact : ticket.customer
        end

        def vid_journal_message_hash(jm)
          entry = {
            'from_address' => jm.from_address,
            'to_address' => jm.to_address,
            'cc_address' => jm.cc_address,
            'bcc_address' => jm.bcc_address,
            'message_date' => vid_format_date(jm.message_date),
            'is_incoming' => jm.is_incoming,
            'content' => jm.content,
            'message_id' => jm.message_id,
            'journal_id' => jm.journal_id,
            'viewed_on' => jm.viewed_on
          }
          if jm.contact.present?
            entry['contact'] = { 'id' => jm.contact_id, 'name' => jm.contact.name }
          end
          if jm.message_file.present?
            entry['message_file'] = vid_attachment_hash(jm.message_file)
          end
          entry
        end

        def vid_attachment_hash(attachment)
          data = {
            'id' => attachment.id,
            'filename' => attachment.filename,
            'filesize' => attachment.filesize,
            'content_type' => attachment.content_type,
            'description' => attachment.description,
            'created_on' => attachment.created_on
          }
          if attachment.respond_to?(:author) && attachment.author
            data['author'] = { 'id' => attachment.author.id, 'name' => attachment.author.name }
          end
          data
        end

        def vid_format_date(date)
          return nil unless date

          respond_to?(:format_date, true) ? format_date(date) : date.to_s
        end

        # ── XML injection ────────────────────────────────────────────────────

        def vid_inject_xml(has_changesets_new, has_journal_messages, has_helpdesk)
          require 'nokogiri'
          doc = Nokogiri::XML(response.body)
          issue_node = doc.at_xpath('/issue')
          return unless issue_node

          vid_add_changesets_new_xml(issue_node, doc) if has_changesets_new
          vid_add_helpdesk_xml(issue_node, doc) if (has_helpdesk || has_journal_messages) && vid_helpdesk_access?

          response.body = doc.to_xml
        end

        def vid_add_changesets_new_xml(parent, doc)
          array_node = vid_xml_node(doc, 'changesets_new', 'type' => 'array')
          @issue.changesets.visible.each do |cs|
            cs_node = vid_xml_node(doc, 'changeset', 'revision' => cs.revision.to_s)
            cs_node.add_child(vid_xml_attrs(doc, 'user', 'id' => cs.user_id.to_s, 'name' => cs.user.name)) if cs.user
            cs_node.add_child(vid_xml_text(doc, 'comments', cs.comments))
            cs_node.add_child(vid_xml_text(doc, 'committed_on', cs.committed_on))
            if cs.repository
              cs_node.add_child(vid_xml_attrs(doc, 'repository',
                'id' => cs.repository.id.to_s,
                'identifier' => cs.repository.identifier.to_s,
                'name' => cs.repository.name.to_s
              ))
            end
            array_node.add_child(cs_node)
          end
          parent.add_child(array_node)
        end

        def vid_add_helpdesk_xml(parent, doc)
          ticket = @issue.helpdesk_ticket
          ht = vid_xml_node(doc, 'helpdesk_ticket')
          ht.add_child(vid_xml_text(doc, 'id', ticket.issue.id))
          ht.add_child(vid_xml_text(doc, 'from_address', ticket.from_address))
          ht.add_child(vid_xml_text(doc, 'to_address', ticket.to_address || ''))
          ht.add_child(vid_xml_text(doc, 'cc_address', ticket.cc_address))
          ht.add_child(vid_xml_text(doc, 'message_id', ticket.message_id))
          ht.add_child(vid_xml_text(doc, 'ticket_date', vid_format_date(ticket.ticket_date)))
          ht.add_child(vid_xml_text(doc, 'content', (ticket.issue.description unless vid_ticket_description_hidden?)))
          ht.add_child(vid_xml_text(doc, 'source', ticket.ticket_source_name))
          ht.add_child(vid_xml_text(doc, 'is_incoming', ticket.is_incoming))
          ht.add_child(vid_xml_text(doc, 'reaction_time', ticket.reaction_time || ''))
          ht.add_child(vid_xml_text(doc, 'first_response_time', ticket.first_response_time || ''))
          ht.add_child(vid_xml_text(doc, 'resolve_time', ticket.resolve_time || ''))
          ht.add_child(vid_xml_text(doc, 'last_agent_response_at', vid_format_date(ticket.last_agent_response_at) || ''))
          ht.add_child(vid_xml_text(doc, 'last_customer_response_at', vid_format_date(ticket.last_customer_response_at) || ''))

          contact = vid_ticket_contact(ticket)
          if contact.present?
            ht.add_child(vid_xml_attrs(doc, 'contact', 'id' => ticket.contact_id.to_s, 'name' => contact.name))
          end

          ht.add_child(vid_xml_text(doc, 'vote', ticket.vote))
          ht.add_child(vid_xml_text(doc, 'vote_comment', ticket.vote_comment))

          if ticket.message_file.present? && !vid_ticket_description_hidden?
            ht.add_child(vid_attachment_xml(doc, 'message_file', ticket.message_file))
          end

          if vid_include_param?('journal_messages')
            jm_array = vid_xml_node(doc, 'journal_messages', 'type' => 'array')
            vid_readable_messages(ticket).each do |jm|
              jm_array.add_child(vid_journal_message_xml(doc, jm))
            end
            ht.add_child(jm_array)
          end

          if vid_include_param?('journals')
            j_array = vid_xml_node(doc, 'journals', 'type' => 'array')
            vid_readable_journals(ticket).each do |j|
              j_node = vid_xml_node(doc, 'journal')
              j_node.add_child(vid_xml_text(doc, 'id', j.id))
              j_node.add_child(vid_xml_text(doc, 'notes', j.notes))
              j_node.add_child(vid_xml_text(doc, 'created_on', j.created_on))
              j_array.add_child(j_node)
            end
            ht.add_child(j_array)
          end

          parent.add_child(ht)
        end

        def vid_journal_message_xml(doc, jm)
          node = vid_xml_node(doc, 'journal_message')
          if jm.contact.present?
            node.add_child(vid_xml_attrs(doc, 'contact', 'id' => jm.contact_id.to_s, 'name' => jm.contact.name))
          end
          node.add_child(vid_xml_text(doc, 'from_address', jm.from_address))
          node.add_child(vid_xml_text(doc, 'to_address', jm.to_address))
          node.add_child(vid_xml_text(doc, 'cc_address', jm.cc_address))
          node.add_child(vid_xml_text(doc, 'bcc_address', jm.bcc_address))
          node.add_child(vid_xml_text(doc, 'message_date', vid_format_date(jm.message_date)))
          node.add_child(vid_xml_text(doc, 'is_incoming', jm.is_incoming))
          node.add_child(vid_xml_text(doc, 'content', jm.content))
          node.add_child(vid_xml_text(doc, 'message_id', jm.message_id))
          node.add_child(vid_xml_text(doc, 'journal_id', jm.journal_id))
          node.add_child(vid_xml_text(doc, 'viewed_on', jm.viewed_on))
          if jm.message_file.present?
            node.add_child(vid_attachment_xml(doc, 'message_file', jm.message_file))
          end
          node
        end

        def vid_attachment_xml(doc, element_name, attachment)
          mf = vid_xml_node(doc, element_name)
          mf.add_child(vid_xml_text(doc, 'id', attachment.id))
          mf.add_child(vid_xml_text(doc, 'filename', attachment.filename))
          mf.add_child(vid_xml_text(doc, 'filesize', attachment.filesize))
          mf.add_child(vid_xml_text(doc, 'content_type', attachment.content_type))
          mf.add_child(vid_xml_text(doc, 'description', attachment.description))
          if attachment.respond_to?(:author) && attachment.author
            mf.add_child(vid_xml_attrs(doc, 'author', 'id' => attachment.author.id.to_s, 'name' => attachment.author.name))
          end
          mf.add_child(vid_xml_text(doc, 'created_on', attachment.created_on))
          mf
        end

        # XML builder helpers

        def vid_xml_node(doc, name, attrs = {})
          node = Nokogiri::XML::Node.new(name, doc)
          attrs.each { |k, v| node[k] = v.to_s }
          node
        end

        def vid_xml_attrs(doc, name, attrs = {})
          vid_xml_node(doc, name, attrs)
        end

        def vid_xml_text(doc, name, value)
          node = Nokogiri::XML::Node.new(name, doc)
          node.content = value.to_s unless value.nil?
          node
        end
      end
    end
  end
end

IssuesController.include(RedmineViewIssueDescription::Patches::IssuesControllerPatch::InstanceMethods)
IssuesController.class_eval do
  before_action :vid_authorize_issue_detail, only: [:show, :edit, :update, :issue_tab]
  before_action :vid_authorize_copy, only: [:new, :create]
  before_action :vid_authorize_self_assignment, :vid_authorize_opening_change, only: [:bulk_update]
  after_action :inject_vid_api_sections, only: [:show]
end
# prepend, not alias_method (Jan, 2026-10-07): see PrependChain.
RedmineViewIssueDescription::PrependChain.wrap(IssuesController, :IssuesPreviousNext, :retrieve_previous_and_next_issue_ids,
                                               with: :retrieve_previous_and_next_issue_ids_with_vid,
                                               without: :retrieve_previous_and_next_issue_ids_without_vid)

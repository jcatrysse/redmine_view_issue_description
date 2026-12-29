# frozen_string_literal: true

require_relative '../test_helper'

# With redmine_xapian installed (tested only there) the search lists attachments
# with a link to the file: only those of issues the user may open.
if Attachment.respond_to?(:search_result_ranks_and_ids)
  class AttachmentSearchAccessTest < Redmine::IntegrationTest
    include RedmineViewIssueDescription::TestHelper

    fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
             :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
             :issues, :enumerations, :versions

    setup do
      set_tmp_attachments_directory
      @project = Project.find('ecookbook')
      @dlopper = User.find_by_login('dlopper')
      @role = Role.find_by_name('Developer')
      vid_grant(@role, :view_files)
      issue = { project: @project, tracker: Tracker.find(1), author: User.find(1) }
      @hidden = attach(Issue.generate!(issue), 'zzfile-hidden.txt')
      @assigned = attach(Issue.generate!(issue.merge(assigned_to: @dlopper)), 'zzfile-assigned.txt')
      @file = attach(@project, 'zzfile-project.txt')
    end

    def attach(container, filename)
      Attachment.create!(container: container, author: User.find(1), filename: filename, file: StringIO.new(filename))
    end

    def found(login, password)
      log_user(login, password)
      get '/search', params: { q: 'zzfile', attachments: 1 }
      assert_response :success
      css_select('#search-results a').filter_map { |link| link['href'][%r{\A/attachments/(\d+)}, 1]&.to_i }.uniq.sort
    end

    test 'only the files the user may open are found' do
      assert_equal [@assigned.id, @file.id], found('dlopper', 'foo')
    end

    test 'every file is found with view_issue_description' do
      vid_grant(@role, :view_issue_description)

      assert_equal [@hidden.id, @assigned.id, @file.id], found('dlopper', 'foo')
    end

    test 'admin finds every file' do
      assert_equal [@hidden.id, @assigned.id, @file.id], found('admin', 'admin')
    end

    test 'the check loads none of the issues and files found' do
      RedmineXapian::XapianSearchService.stubs(:search).returns([])
      loaded = 0
      counter = ->(*, payload) { loaded += payload[:record_count] if %w[Issue Attachment].include?(payload[:class_name]) }
      ids = nil
      ActiveSupport::Notifications.subscribed(counter, 'instantiation.active_record') do
        ids = Attachment.search_result_ranks_and_ids(['zzfile'], @dlopper, nil, attachments: '1').map(&:last)
      end

      assert_equal [@assigned.id, @file.id], ids.sort
      assert_equal 0, loaded
    end

    if defined?(HelpdeskTicket)
      def attach_messages(issue)
        contact = Contact.create!(first_name: 'Jane', last_name: 'Customer', email: 'jane@example.net',
                                  project: @project, projects: [@project])
        ticket = HelpdeskTicket.create!(issue: issue, contact: contact, ticket_date: Time.now,
                                        source: HelpdeskTicket::HELPDESK_EMAIL_SOURCE)
        journal = Journal.create!(journalized: issue, user: User.find(1), notes: 'Reply')
        reply = JournalMessage.create!(journal: journal, contact: contact, from_address: 'jane@example.net',
                                       is_incoming: true, message_date: Time.now)
        [attach(ticket, 'message.eml'), attach(reply, 'reply.eml')]
      end

      def stub_hits(messages)
        hits = messages.map { |message| [message.created_on.to_i, message.id] }
        RedmineXapian::XapianSearchService.stubs(:search).returns(hits)
      end

      def search_messages
        Attachment.search_result_ranks_and_ids(['message'], @dlopper, nil, attachments: '1').map(&:last)
      end

      test 'the stored emails of a ticket the user may not open are left out' do
        hidden = attach_messages(@hidden.container)
        assigned = attach_messages(@assigned.container)
        stub_hits(hidden + assigned)

        assert_equal assigned.map(&:id), search_messages.sort
      end

      test 'the check costs no query per stored email' do
        count_queries = lambda do |messages|
          stub_hits(messages)
          queries = 0
          counter = ->(*, payload) { queries += 1 unless payload[:name] == 'SCHEMA' || payload[:cached] }
          ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { search_messages }
          queries
        end
        messages = Array.new(6) do
          attach_messages(Issue.generate!(project: @project, tracker: Tracker.find(1), author: User.find(1)))
        end
        count_queries.call(messages.first) # warm up

        assert_equal count_queries.call(messages.first), count_queries.call(messages.flatten)
      end
    end
  end
end

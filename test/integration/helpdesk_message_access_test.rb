# frozen_string_literal: true

require_relative '../test_helper'

# The stored email of a helpdesk ticket or reply is an attachment of the ticket,
# not of the issue. It holds the customer's message, so it follows the issue
# page as well (tested where redmine_contacts_helpdesk is installed).
if defined?(HelpdeskTicket)
  class HelpdeskMessageAccessTest < Redmine::IntegrationTest
    include RedmineViewIssueDescription::TestHelper

    fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
             :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
             :issues, :enumerations

    MESSAGE = "From: jane@example.net\r\nTo: support@example.net\r\nSubject: Question\r\n\r\nSynthetic question\r\n"

    setup do
      set_tmp_attachments_directory
      @project = Project.find('ecookbook')
      @project.enable_module!(:contacts)
      @project.enable_module!(:contacts_helpdesk)
      @role = Role.find_by_name('Developer') # dlopper
      vid_grant(@role, :view_helpdesk_tickets)
      @issue = Issue.generate!(project: @project, tracker: Tracker.find(1), author: User.find(1))
      contact = Contact.create!(first_name: 'Jane', last_name: 'Customer', email: 'jane@example.net',
                                project: @project, projects: [@project])
      ticket = HelpdeskTicket.create!(issue: @issue, contact: contact, from_address: 'jane@example.net',
                                      ticket_date: Time.now, source: HelpdeskTicket::HELPDESK_EMAIL_SOURCE)
      journal = Journal.create!(journalized: @issue, user: User.find(1), notes: 'Reply')
      reply = JournalMessage.create!(journal: journal, contact: contact, from_address: 'jane@example.net',
                                     is_incoming: true, message_date: Time.now)
      @messages = [ticket, reply].map do |container|
        Attachment.create!(container: container, author: User.find(1), filename: 'message.eml',
                           content_type: 'message/rfc822', file: StringIO.new(MESSAGE))
      end
    end

    def statuses
      @messages.flat_map do |message|
        ["/attachments/#{message.id}", "/attachments/download/#{message.id}/message.eml",
         "/helpdesk_email_preview/#{message.id}?project_id=ecookbook"].map do |route|
          get route
          response.status
        end
      end
    end

    test 'the activity shows the ticket and the reply without a link to an issue that is refused' do
      vid_grant(@role, :view_activities)
      log_user('dlopper', 'foo')
      get '/projects/ecookbook/activity', params: { show_helpdesk_tickets: 1 }
      assert_response :success
      assert_select '#activity dt', text: /##{@issue.id}/, count: 2
      assert_select "#activity dt a[href^='/issues/#{@issue.id}']", count: 0

      vid_grant(@role, :view_issue_description)
      get '/projects/ecookbook/activity', params: { show_helpdesk_tickets: 1 }
      assert_select "#activity dt a[href^='/issues/#{@issue.id}']", count: 2
    end

    test 'the activity feed has no link and no text of a ticket and a reply that are refused' do
      vid_grant(@role, :view_activities)
      @issue.update_column(:description, 'Vidfeed question')
      Journal.where(journalized_id: @issue.id).update_all(notes: 'Vidfeed reply')
      log_user('dlopper', 'foo')
      get '/projects/ecookbook/activity.atom', params: { show_helpdesk_tickets: 1 }
      assert_response :success
      assert_select 'entry title', text: /##{@issue.id}/, count: 2
      assert_select "entry link[href*='/issues/#{@issue.id}']", 0
      assert_not_includes response.body, 'Vidfeed'

      vid_grant(@role, :view_issue_description)
      get '/projects/ecookbook/activity.atom', params: { show_helpdesk_tickets: 1 }
      assert_select "entry link[href*='/issues/#{@issue.id}']", 2
      assert_includes response.body, 'Vidfeed question'
      assert_includes response.body, 'Vidfeed reply'
    end

    test 'no stored email without detail access' do
      log_user('dlopper', 'foo')

      assert_equal [403, 403, 404] * 2, statuses
    end

    test 'the stored email with view_issue_description' do
      vid_grant(@role, :view_issue_description)
      log_user('dlopper', 'foo')

      assert_equal [200] * 6, statuses
    end

    test 'the stored email for the assignee' do
      @issue.update!(assigned_to: User.find_by_login('dlopper'))
      log_user('dlopper', 'foo')

      assert_equal [200] * 6, statuses
    end

    test 'view_issue_description alone is not enough: the helpdesk permission stays needed' do
      vid_grant(@role, :view_issue_description)
      @role.remove_permission!(:view_helpdesk_tickets)
      log_user('dlopper', 'foo')

      assert_equal [403] * 6, statuses
    end
  end
end

# frozen_string_literal: true

require_relative '../test_helper'

# With redmine_xapian installed (skipped otherwise) the search lists attachments
# with a link to the file: only those of issues the user may open.
class AttachmentSearchAccessTest < Redmine::IntegrationTest
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :versions

  setup do
    skip 'redmine_xapian is not installed' unless Attachment.respond_to?(:search_result_ranks_and_ids)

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

  test 'the stored email of a ticket the user may not open is left out' do
    skip 'redmine_contacts_helpdesk is not installed' unless defined?(HelpdeskTicket)

    contact = Contact.create!(first_name: 'Jane', last_name: 'Customer', email: 'jane@example.net',
                              project: @project, projects: [@project])
    messages = [@hidden, @assigned].map do |attachment|
      attach(HelpdeskTicket.create!(issue: attachment.container, contact: contact, ticket_date: Time.now,
                                    source: HelpdeskTicket::HELPDESK_EMAIL_SOURCE), 'message.eml')
    end
    hits = messages.map { |message| [message.created_on.to_i, message.id] }
    RedmineXapian::XapianSearchService.stubs(:search).returns(hits)

    results = Attachment.search_result_ranks_and_ids(['message'], @dlopper, nil, attachments: '1')
    assert_equal [messages.last.id], results.map(&:last)
  end
end

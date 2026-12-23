# frozen_string_literal: true

require_relative '../test_helper'

# include=helpdesk_ticket on GET /issues/:id.json and .xml, with
# redmine_contacts_helpdesk installed (skipped otherwise). Helpdesk 4.3
# renamed HelpdeskTicket#customer to #contact.
class IssuesApiHelpdeskTest < Redmine::IntegrationTest
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations

  setup do
    skip 'redmine_contacts_helpdesk is not installed' unless defined?(HelpdeskTicket)

    Setting.rest_api_enabled = '1'
    @project = Project.find('ecookbook')
    @project.enable_module!(:contacts)
    @project.enable_module!(:contacts_helpdesk)
    @role = Role.find_by_name('Developer') # dlopper
    @issue = Issue.generate!(project: @project, tracker: Tracker.find(1), author: User.find(1),
                             description: 'Mail body')
    contact = Contact.create!(first_name: 'Jane', last_name: 'Customer', email: 'jane@example.net',
                              project: @project, projects: [@project])
    HelpdeskTicket.create!(issue: @issue, contact: contact, from_address: 'jane@example.net',
                           ticket_date: Time.now, source: HelpdeskTicket::HELPDESK_EMAIL_SOURCE)
  end

  test 'JSON: helpdesk_ticket with its contact' do
    get "/issues/#{@issue.id}.json", params: { include: 'helpdesk_ticket' }, headers: credentials('admin')
    assert_response :success
    ticket = response.parsed_body['issue']['helpdesk_ticket']
    assert ticket, 'no helpdesk_ticket section'
    assert_equal 'Jane Customer', ticket['contact']['name']
    assert_equal 'Mail body', ticket['content']
  end

  test 'XML: helpdesk_ticket with its contact' do
    get "/issues/#{@issue.id}.xml", params: { include: 'helpdesk_ticket' }, headers: credentials('admin')
    assert_response :success
    contact = Nokogiri::XML(response.body).at_xpath('/issue/helpdesk_ticket/contact')
    assert contact, 'no helpdesk_ticket/contact'
    assert_equal 'Jane Customer', contact['name']
  end

  test 'journal_messages also brings the ticket' do
    get "/issues/#{@issue.id}.json", params: { include: 'journal_messages' }, headers: credentials('admin')
    assert_response :success
    assert_equal [], response.parsed_body['issue']['helpdesk_ticket']['journal_messages']
  end

  test 'no helpdesk_ticket without view_helpdesk_tickets' do
    vid_grant(@role, :view_issue_description)
    get "/issues/#{@issue.id}.json", params: { include: 'helpdesk_ticket' }, headers: credentials('dlopper', 'foo')
    assert_response :success
    assert_not response.parsed_body['issue'].key?('helpdesk_ticket')
  end

  test 'helpdesk_ticket with view_helpdesk_tickets and view_issue_description' do
    vid_grant(@role, :view_issue_description, :view_helpdesk_tickets)
    get "/issues/#{@issue.id}.json", params: { include: 'helpdesk_ticket' }, headers: credentials('dlopper', 'foo')
    assert_response :success
    assert_equal 'Jane Customer', response.parsed_body['issue']['helpdesk_ticket']['contact']['name']
  end

  test 'journals and journal_messages leave out the private notes the user may not read' do
    @role.remove_permission!(:view_private_notes)
    vid_grant(@role, :view_issue_description, :view_helpdesk_tickets)
    add_message('Public note', author: User.find(1))
    add_message('Private note', author: User.find(1), private_notes: true)
    add_message('Own private note', author: User.find_by_login('dlopper'), private_notes: true)

    assert_equal [['Public note', 'Own private note']] * 4, notes_and_messages('dlopper', 'foo')

    @role.add_permission!(:view_private_notes)
    assert_equal [['Public note', 'Private note', 'Own private note']] * 4, notes_and_messages('dlopper', 'foo')
  end

  def add_message(notes, author:, private_notes: false)
    journal = Journal.create!(journalized: @issue, user: author, notes: notes, private_notes: private_notes)
    JournalMessage.create!(journal: journal, contact: @issue.helpdesk_ticket.contact,
                           from_address: 'jane@example.net', message_date: Time.now, is_incoming: true)
  end

  # The texts of journals and journal_messages, from JSON and from XML
  def notes_and_messages(*login)
    params = { include: 'helpdesk_ticket,journals,journal_messages' }
    get "/issues/#{@issue.id}.json", params: params, headers: credentials(*login)
    json = response.parsed_body['issue']['helpdesk_ticket']
    get "/issues/#{@issue.id}.xml", params: params, headers: credentials(*login)
    xml = Nokogiri::XML(response.body).at_xpath('/issue/helpdesk_ticket')
    [json['journals'].sort_by { |j| j['id'] }.pluck('notes'),
     json['journal_messages'].sort_by { |m| m['journal_id'] }.pluck('content'),
     xml.xpath('journals/journal').sort_by { |j| j.at_xpath('id').text.to_i }.map { |j| j.at_xpath('notes').text },
     xml.xpath('journal_messages/journal_message').sort_by { |m| m.at_xpath('journal_id').text.to_i }
        .map { |m| m.at_xpath('content').text }]
  end

  # redmine_issue_field_visibility hides core fields per role; the source email
  # of a ticket holds the description too.
  if Redmine::Plugin.installed?(:redmine_issue_field_visibility)
    test 'no content and no source email when the description is hidden from the user' do
      vid_grant(@role, :view_issue_description, :view_helpdesk_tickets)
      Attachment.create!(container: @issue.helpdesk_ticket, author: User.find(1), filename: 'message.eml',
                         file: 'Mail body')
      assert_equal ['Mail body', 'message.eml', 'Mail body', 'message.eml'], content_and_source('dlopper', 'foo')

      hidden = { 'hiddenfields' => { @role.id.to_s => { 'description' => '1' } } }
      with_settings plugin_redmine_issue_field_visibility: hidden do
        assert_equal [nil, nil, '', nil], content_and_source('dlopper', 'foo')
        assert_equal ['Mail body', 'message.eml', 'Mail body', 'message.eml'], content_and_source('admin')
      end
    end

    # content and message_file of the ticket, from JSON and from XML
    def content_and_source(*login)
      get "/issues/#{@issue.id}.json", params: { include: 'helpdesk_ticket' }, headers: credentials(*login)
      json = response.parsed_body['issue']['helpdesk_ticket']
      assert_equal 'Jane Customer', json['contact']['name']
      get "/issues/#{@issue.id}.xml", params: { include: 'helpdesk_ticket' }, headers: credentials(*login)
      xml = Nokogiri::XML(response.body).at_xpath('/issue/helpdesk_ticket')
      [json['content'], json.dig('message_file', 'filename'),
       xml.at_xpath('content').text, xml.at_xpath('message_file/filename')&.text]
    end
  end
end

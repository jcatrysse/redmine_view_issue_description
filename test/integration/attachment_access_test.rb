# frozen_string_literal: true

require_relative '../test_helper'

# The attachments of an issue follow the issue page: whoever may not open the
# issue gets them through no route of core (page, download, thumbnail, zip,
# edit, REST API) and does not see them in the issue lists or in a preview.
class AttachmentAccessTest < Redmine::IntegrationTest
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :workflows, :watchers, :journals, :journal_details

  setup do
    set_tmp_attachments_directory
    Setting.rest_api_enabled = '1'
    @project = Project.find('ecookbook')
    @dlopper = User.find_by_login('dlopper') # Developer in ecookbook
    @role = Role.find_by_name('Developer')
    @role.add_permission!(:edit_issues)
    @issue = Issue.generate!(project: @project, tracker: Tracker.find(1), author: User.find(1),
                             subject: 'Issue with files')
    @text = attach('offer.txt', 'Synthetic offer', 'text/plain')
    @image = attach('scan.png', File.binread(Rails.root.join('test/fixtures/files/2010/11/101123161450_testfile_1.png')),
                    'image/png')
    @journal = Journal.create!(journalized: @issue, user: User.find(1), notes: 'Two files')
    [@text, @image].each do |attachment|
      JournalDetail.create!(journal: @journal, property: 'attachment', prop_key: attachment.id.to_s,
                            value: attachment.filename)
    end
  end

  def attach(filename, content, type)
    Attachment.create!(container: @issue, author: User.find(1), filename: filename, content_type: type,
                       file: StringIO.new(content))
  end

  def read_routes
    ["/attachments/#{@text.id}", "/attachments/#{@text.id}/offer.txt",
     "/attachments/download/#{@text.id}", "/attachments/download/#{@text.id}/offer.txt",
     "/attachments/#{@image.id}", "/attachments/thumbnail/#{@image.id}", "/attachments/thumbnail/#{@image.id}/200",
     "/attachments/issues/#{@issue.id}/download", "/attachments/journals/#{@journal.id}/download"]
  end

  def read_statuses
    read_routes.index_with do |route|
      get route
      response.status
    end
  end

  def assert_reads_everything
    refused = read_statuses.reject { |route, status| status == 200 || (route.include?('thumbnail') && status == 404) }
    assert_empty refused
  end

  def assert_reads_nothing
    assert_equal({ 403 => read_routes }, read_statuses.group_by(&:last).transform_values { |pairs| pairs.map(&:first) })
  end

  test 'the member sees the issue in the list but none of its attachments through any route' do
    log_user('dlopper', 'foo')
    get '/projects/ecookbook/issues', params: { set_filter: 1 }
    assert_response :success
    assert_select "tr#issue-#{@issue.id} td.subject", text: 'Issue with files'

    assert_reads_nothing
  end

  test 'a grant for another tracker gives no attachment' do
    vid_grant(@role, :view_issue_description)
    @role.permissions_all_trackers = @role.permissions_all_trackers.merge('view_issue_description' => '0')
    @role.permissions_tracker_ids = @role.permissions_tracker_ids.merge('view_issue_description' => ['2'])
    @role.save!
    log_user('dlopper', 'foo')

    assert_reads_nothing
  end

  test 'view_issue_description gives the attachments' do
    vid_grant(@role, :view_issue_description)
    log_user('dlopper', 'foo')

    assert_reads_everything
  end

  test 'the assignee gets the attachments' do
    @issue.update!(assigned_to: @dlopper)
    log_user('dlopper', 'foo')

    assert_reads_everything
  end

  test 'a watcher gets the attachments with view_watched_issues only' do
    Watcher.create!(watchable: @issue, user: @dlopper)
    log_user('dlopper', 'foo')
    assert_reads_nothing

    vid_grant(@role, :view_watched_issues)
    assert_reads_everything
  end

  test 'admin gets the attachments' do
    log_user('admin', 'admin')

    assert_reads_everything
  end

  test 'REST API: the attachment is refused without detail access and given with it' do
    routes = ["/attachments/#{@text.id}.json", "/attachments/#{@text.id}.xml", "/attachments/download/#{@text.id}/offer.txt"]
    routes.each do |route|
      get route, headers: credentials('dlopper', 'foo')
      assert_response :forbidden, route
    end

    vid_grant(@role, :view_issue_description)
    routes.each do |route|
      get route, headers: credentials('dlopper', 'foo')
      assert_response :success, route
    end
  end

  test 'REST API: no change and no removal without detail access' do
    put "/attachments/#{@text.id}.json", params: { attachment: { filename: 'renamed.txt' } },
                                         headers: credentials('dlopper', 'foo')
    assert_response :forbidden
    assert_equal 'offer.txt', @text.reload.filename

    delete "/attachments/#{@text.id}.json", headers: credentials('dlopper', 'foo')
    assert_response :forbidden
    assert Attachment.exists?(@text.id)
  end

  test 'REST API: change and removal with detail access' do
    vid_grant(@role, :view_issue_description)
    put "/attachments/#{@text.id}.json", params: { attachment: { filename: 'renamed.txt' } },
                                         headers: credentials('dlopper', 'foo')
    assert_response :no_content
    assert_equal 'renamed.txt', @text.reload.filename

    delete "/attachments/#{@text.id}.json", headers: credentials('dlopper', 'foo')
    assert_response :no_content
    assert_not Attachment.exists?(@text.id)
  end

  test 'the form with all attachments of the issue is not found without detail access' do
    log_user('dlopper', 'foo')
    get "/attachments/issues/#{@issue.id}/edit"
    assert_response :not_found
    patch "/attachments/issues/#{@issue.id}", params: { attachments: { @text.id => { filename: 'renamed.txt' } } }
    assert_response :not_found
    assert_equal 'offer.txt', @text.reload.filename

    vid_grant(@role, :view_issue_description)
    get "/attachments/issues/#{@issue.id}/edit"
    assert_response :success
    assert_select "input[value='offer.txt']"
  end

  test 'issue list: the attachments column is empty without detail access' do
    columns = { set_filter: 1, c: %w[subject attachments] }
    log_user('dlopper', 'foo')
    get '/projects/ecookbook/issues', params: columns
    assert_select "tr#issue-#{@issue.id} td.subject"
    assert_select "tr#issue-#{@issue.id} td.attachments a", 0
    get '/projects/ecookbook/issues.csv', params: columns
    assert_includes response.body, 'Issue with files'
    assert_not_includes response.body, 'offer.txt'

    vid_grant(@role, :view_issue_description)
    get '/projects/ecookbook/issues', params: columns
    assert_select "tr#issue-#{@issue.id} td.attachments a", text: 'offer.txt'
    get '/projects/ecookbook/issues.csv', params: columns
    assert_includes response.body, 'offer.txt'
  end

  test 'REST API: include=attachments in the list is empty without detail access' do
    names = lambda do
      get '/projects/ecookbook/issues.json', params: { include: 'attachments', limit: 100 },
                                             headers: credentials('dlopper', 'foo')
      assert_response :success
      issue = response.parsed_body['issues'].detect { |i| i['id'] == @issue.id }
      issue['attachments'].map { |attachment| attachment['filename'] }
    end
    assert_equal [], names.call

    vid_grant(@role, :view_issue_description)
    assert_equal %w[offer.txt scan.png], names.call
  end

  test 'a preview for the issue is refused without detail access' do
    preview = { params: { issue_id: @issue.id, text: 'attachment:offer.txt' } }
    log_user('dlopper', 'foo')
    post '/issues/preview', **preview
    assert_response :forbidden

    vid_grant(@role, :view_issue_description)
    post '/issues/preview', **preview
    assert_response :success
    assert_select "a[href='/attachments/#{@text.id}']"
  end

  test 'a preview without an issue still works' do
    log_user('dlopper', 'foo')
    post '/issues/preview', params: { project_id: 'ecookbook', text: 'New issue' }
    assert_response :success
    assert_select 'p', text: 'New issue'
  end

  test 'an attachment that is not on an issue stays as core has it' do
    vid_grant(@role, :view_wiki_pages, :view_files)
    upload = Attachment.create!(author: @dlopper, filename: 'draft.txt', file: StringIO.new('Draft'))
    version = Attachment.create!(container: @project.versions.first, author: User.find(1), filename: 'release.txt',
                                 file: StringIO.new('Release'))
    log_user('dlopper', 'foo')
    [upload, version].each do |attachment|
      get "/attachments/download/#{attachment.id}"
      assert_response :success, attachment.filename
    end
  end
end

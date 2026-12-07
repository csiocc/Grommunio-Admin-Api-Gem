# frozen_string_literal: true

RSpec.describe GrommunioAdminApi::Api::Users do
  before { stub_login }

  let(:client) { build_client }
  let(:user_payload) do
    {
      "ID" => 44,
      "username" => "user@asc-test.ch",
      "domainID" => 12,
      "orgID" => 12,
      "status" => 0,
      "ldapID" => "opaque-ldap-id",
      "aliases" => ["alias@asc-test.ch"],
      "altnames" => [],
      "properties" => { "displayname" => "Test User" },
      "roles" => [],
      "maildir" => "/var/lib/gromox/user/1/2",
      "lang" => "de_DE",
      "homeserver" => nil,
      "privArchive" => true,
      "forward" => nil
    }
  end

  describe "#list" do
    it "lists users with exact query encoding" do
      list = stub_get("/domains/12/users", { "count" => 1, "data" => [user_payload] },
                      query: { "level" => "2", "limit" => "50", "offset" => "0", "username" => "user@asc-test.ch" })

      result = client.users.list(domain_id: 12, level: 2, limit: 50, offset: 0, username: "user@asc-test.ch")

      expect(list).to have_been_requested.once
      expect(result.first.username).to eq("user@asc-test.ch")
    end

    it "reads properties for an exact username filter" do
      list = stub_get("/domains/12/users", { "count" => 1, "data" => [user_payload] },
                      query: { "username" => "user@asc-test.ch", "properties" => "displayname,smtpaddress" })

      user = client.users.list(domain_id: 12, username: "user@asc-test.ch",
                               properties: "displayname,smtpaddress").first

      expect(list).to have_been_requested.once
      expect(user.property(:displayname)).to eq("Test User")
    end

    it "sends one sort parameter per field, in the given order" do
      list = stub_get("/domains/12/users?sort=status,desc&sort=ID", { "count" => 0, "data" => [] })

      client.users.list(domain_id: 12, sort: ["status,desc", "ID"])

      expect(list).to have_been_requested.once
    end
  end

  describe "#get" do
    it "returns nil for properties absent from a single-user response" do
      stub_get("/domains/12/users/44", user_payload.except("properties"))

      user = client.users.get(domain_id: 12, user_id: 44)

      expect(user.properties).to be_nil
      expect(user.property(:storagequotalimit)).to be_nil
    end

    it "gets one user with all declared fields and raw preservation" do
      stub_get("/domains/12/users/44", user_payload)

      user = client.users.get(domain_id: 12, user_id: 44)

      expect(user).to have_attributes(
        id: 44, username: "user@asc-test.ch", domain_id: 12, organization_id: 12,
        status: 0, ldap_id: "opaque-ldap-id", aliases: ["alias@asc-test.ch"], altnames: [],
        properties: { "displayname" => "Test User" }, roles: [],
        maildir: "/var/lib/gromox/user/1/2", lang: "de_DE", homeserver: nil
      )
      expect(user["privArchive"]).to be(true)
      expect(user.key?("forward")).to be(true)
    end
  end

  describe "#all" do
    it "paginates lazily through all users of a domain" do
      stub_get("/domains/12/users", { "count" => 3, "data" => [{ "ID" => 1 }, { "ID" => 2 }] },
               query: { "limit" => "2", "offset" => "0" })
      stub_get("/domains/12/users", { "count" => 3, "data" => [{ "ID" => 3 }] },
               query: { "limit" => "2", "offset" => "2" })

      expect(client.users.all(domain_id: 12, page_size: 2).map(&:id).to_a).to eq([1, 2, 3])
    end

    it "forwards the list filters to every page request" do
      query = { "level" => "2", "username" => "user@asc-test.ch", "properties" => "displayname,smtpaddress",
                "sort" => "ID" }
      page1 = stub_get("/domains/12/users", { "count" => 3, "data" => [{ "ID" => 1 }, { "ID" => 2 }] },
                       query: query.merge("limit" => "2", "offset" => "0"))
      page2 = stub_get("/domains/12/users", { "count" => 3, "data" => [{ "ID" => 3 }] },
                       query: query.merge("limit" => "2", "offset" => "2"))

      users = client.users.all(domain_id: 12, level: 2, username: "user@asc-test.ch",
                               properties: "displayname,smtpaddress", sort: "ID", page_size: 2).to_a

      expect(users.map(&:id)).to eq([1, 2, 3])
      expect(page1).to have_been_requested.once
      expect(page2).to have_been_requested.once
    end
  end

  describe "status predicates" do
    def user_with_status(status)
      GrommunioAdminApi::Resources::User.new(user_payload.merge("status" => status))
    end

    it "maps the documented status values" do
      expect(user_with_status(0)).to have_attributes(normal?: true, suspended?: false, unknown_status?: false)
      expect(user_with_status(1)).to have_attributes(suspended?: true, normal?: false)
      expect(user_with_status(3)).to have_attributes(deleted?: true, normal?: false)
      expect(user_with_status(4)).to have_attributes(shared_mailbox?: true, normal?: false)
    end

    it "maps contact and preserves unknown upstream statuses" do
      expect(user_with_status(5)).to have_attributes(contact?: true, normal?: false)
      expect(user_with_status(2)).to have_attributes(
        unknown_status?: true, status: 2,
        normal?: false, suspended?: false, deleted?: false, shared_mailbox?: false, contact?: false
      )
    end
  end

  describe "no lazy loading" do
    it "reads every declared field without any further HTTP request" do
      stub_get("/domains/12/users", { "count" => 1, "data" => [user_payload] })

      user = client.users.list(domain_id: 12).first
      WebMock.reset!

      expect(user).to have_attributes(
        id: 44, username: "user@asc-test.ch", domain_id: 12, organization_id: 12, status: 0,
        ldap_id: "opaque-ldap-id", aliases: ["alias@asc-test.ch"], altnames: [],
        properties: { "displayname" => "Test User" }, roles: [],
        maildir: "/var/lib/gromox/user/1/2", lang: "de_DE", homeserver: nil
      )
      expect(user.property(:displayname)).to eq("Test User")
      expect_no_http_requests
    end
  end

  describe "#create" do
    it "posts the userInit payload as JSON and returns the created user" do
      attributes = { username: "info@asc-test.ch", status: 4,
                     properties: { displayname: "Info" } }
      created_payload = user_payload.merge("ID" => 77, "username" => "info@asc-test.ch", "status" => 4)
      post = stub_write(:post, "/domains/12/users", status: 201, json: attributes, body: created_payload)

      created = build_client(mode: :full_write).users.create(domain_id: 12, attributes: attributes)

      expect(post).to have_been_requested.once
      expect(created).to be_a(GrommunioAdminApi::Resources::User)
      expect(created).to have_attributes(id: 77, username: "info@asc-test.ch", status: 4)
      expect(created).to be_shared_mailbox
    end

    it "returns a generic resource for a 2xx that carries no user data" do
      stub_write(:post, "/domains/12/users", status: 201, json: { username: "info@asc-test.ch" },
                                             body: { "message" => "created" })

      created = build_client(mode: :full_write).users.create(domain_id: 12,
                                                             attributes: { username: "info@asc-test.ch" })

      expect(created).to be_an_instance_of(GrommunioAdminApi::Resource)
      expect(created["message"]).to eq("created")
      expect(created).not_to respond_to(:id)
    end

    it "is rejected before any socket access in sync_only mode" do
      expect do
        build_client(mode: :sync_only).users.create(domain_id: 12, attributes: { username: "x@y.ch" })
      end.to raise_error(GrommunioAdminApi::SyncOperationNotAllowedError)

      expect_no_http_requests
    end
  end

  describe "#update" do
    it "patches the userUpdate payload as JSON and returns the updated user" do
      attributes = { properties: { displayname: "Room 1", addressbookroomcapacity: nil } }
      updated_payload = user_payload.merge("status" => 4, "properties" => { "displayname" => "Room 1" })
      patch = stub_write(:patch, "/domains/12/users/44", json: attributes, body: updated_payload)

      updated = build_client(mode: :full_write).users.update(domain_id: 12, user_id: 44, attributes: attributes)

      expect(patch).to have_been_requested.once
      expect(updated).to be_a(GrommunioAdminApi::Resources::User)
      expect(updated).to have_attributes(id: 44, status: 4)
      expect(updated.property(:displayname)).to eq("Room 1")
    end

    it "returns a generic resource for a 2xx that carries no user data" do
      stub_write(:patch, "/domains/12/users/44", json: { status: 4 }, body: { "message" => "updated" })

      updated = build_client(mode: :full_write).users.update(domain_id: 12, user_id: 44, attributes: { status: 4 })

      expect(updated).to be_an_instance_of(GrommunioAdminApi::Resource)
      expect(updated["message"]).to eq("updated")
    end

    it "is rejected before any socket access in sync_only mode" do
      expect do
        build_client(mode: :sync_only).users.update(domain_id: 12, user_id: 44, attributes: { status: 4 })
      end.to raise_error(GrommunioAdminApi::SyncOperationNotAllowedError)

      expect_no_http_requests
    end
  end

  describe "#delete" do
    it "deletes one user and keeps the mailbox store by default" do
      delete = stub_write(:delete, "/domains/12/users/44?deleteFiles=false", body: { "message" => "isded" })

      answer = build_client(mode: :full_write).users.delete(domain_id: 12, user_id: 44)

      expect(delete).to have_been_requested.once
      expect(answer).to be_an_instance_of(GrommunioAdminApi::Resource)
      expect(answer["message"]).to eq("isded")
      expect(answer["taskID"]).to be_nil
    end

    it "sends both flags when the caller sets them" do
      delete = stub_write(:delete, "/domains/12/users/44?deleteFiles=true&deleteChatUser=false",
                          body: { "message" => "isded" })

      build_client(mode: :full_write).users
                                     .delete(domain_id: 12, user_id: 44, delete_files: true, delete_chat_user: false)

      expect(delete).to have_been_requested.once
    end

    it "returns the task of a deletion the server finishes in the background" do
      deferred = { "message" => "Store in use, user marked as deleted. Deletion continues in background task #7",
                   "taskID" => 7 }
      stub_write(:delete, "/domains/12/users/44?deleteFiles=true", status: 202, body: deferred)

      answer = build_client(mode: :full_write).users.delete(domain_id: 12, user_id: 44, delete_files: true)

      expect(answer["taskID"]).to eq(7)
    end

    it "raises when the store is in use and the deletion cannot be deferred" do
      stub_write(:delete, "/domains/12/users/44?deleteFiles=false",
                 status: 409, body: { "message" => "Cannot delete user: store in use" })

      expect { build_client(mode: :full_write).users.delete(domain_id: 12, user_id: 44) }
        .to raise_error(GrommunioAdminApi::ClientError) { |error| expect(error.status).to eq(409) }
    end

    it "raises NotFoundError for a user that is already gone" do
      stub_write(:delete, "/domains/12/users/44?deleteFiles=false",
                 status: 404, body: { "message" => "User #44 not found" })

      expect { build_client(mode: :full_write).users.delete(domain_id: 12, user_id: 44) }
        .to raise_error(GrommunioAdminApi::NotFoundError)
    end

    it "is rejected before any socket access in sync_only mode" do
      expect { build_client(mode: :sync_only).users.delete(domain_id: 12, user_id: 44) }
        .to raise_error(GrommunioAdminApi::SyncOperationNotAllowedError)

      expect_no_http_requests
    end
  end

  describe "delegates and sendas" do
    %i[delegates sendas].each do |list|
      it "reads #{list} as plain addresses" do
        get = stub_get("/domains/12/users/44/#{list}", { "data" => ["a@asc-test.ch", "b@asc-test.ch"] })

        result = client.users.public_send(list, domain_id: 12, user_id: 44)

        expect(get).to have_been_requested.once
        expect(result).to eq(["a@asc-test.ch", "b@asc-test.ch"])
        expect(result).to be_frozen
      end

      it "returns an empty list when #{list} has no data key" do
        stub_get("/domains/12/users/44/#{list}", {})

        expect(client.users.public_send(list, domain_id: 12, user_id: 44)).to eq([])
      end

      it "replaces the whole #{list} list with a bare JSON array" do
        put = stub_write(:put, "/domains/12/users/44/#{list}", json: ["a@asc-test.ch"])

        result = build_client(mode: :full_write).users
                                                .public_send(:"set_#{list}", domain_id: 12, user_id: 44,
                                                                             addresses: ["a@asc-test.ch"])

        expect(put).to have_been_requested.once
        expect(result).to be_nil
      end

      it "refuses a nil #{list} list instead of clearing it upstream" do
        expect do
          build_client(mode: :full_write).users
                                         .public_send(:"set_#{list}", domain_id: 12, user_id: 44, addresses: nil)
        end.to raise_error(ArgumentError, /Array/)

        expect_no_http_requests
      end

      it "refuses a hash #{list} list instead of sending nested pairs" do
        expect do
          build_client(mode: :full_write).users
                                         .public_send(:"set_#{list}", domain_id: 12, user_id: 44,
                                                                      addresses: { "a@asc-test.ch" => true })
        end.to raise_error(ArgumentError, /Array/)

        expect_no_http_requests
      end

      it "raises when the #{list} envelope is not the documented shape" do
        stub_get("/domains/12/users/44/#{list}", { "data" => { "a@asc-test.ch" => 1 } })

        expect { client.users.public_send(list, domain_id: 12, user_id: 44) }
          .to raise_error(GrommunioAdminApi::ParseError, /data/)
      end

      it "sends an empty array when #{list} is cleared" do
        put = stub_write(:put, "/domains/12/users/44/#{list}", json: [])

        build_client(mode: :full_write).users
                                       .public_send(:"set_#{list}", domain_id: 12, user_id: 44, addresses: [])

        expect(put).to have_been_requested.once
      end
    end
  end

  describe "store access" do
    it "reads the folder member entries as resources" do
      get = stub_get("/domains/12/users/44/storeAccess",
                     { "data" => [{ "memberID" => "3", "displayName" => "Kim", "username" => "kim@asc-test.ch" }] })

      result = client.users.store_access(domain_id: 12, user_id: 44)

      expect(get).to have_been_requested.once
      expect(result.size).to eq(1)
      expect(result.first["username"]).to eq("kim@asc-test.ch")
    end

    it "grants one address additively" do
      post = stub_write(:post, "/domains/12/users/44/storeAccess", status: 201,
                                                                   json: { username: "kim@asc-test.ch" })

      build_client(mode: :full_write).users
                                     .grant_store_access(domain_id: 12, user_id: 44, address: "kim@asc-test.ch")

      expect(post).to have_been_requested.once
    end

    it "replaces the whole list through the usernames wrapper" do
      put = stub_write(:put, "/domains/12/users/44/storeAccess",
                       json: { usernames: ["kim@asc-test.ch"] })

      build_client(mode: :full_write).users
                                     .set_store_access(domain_id: 12, user_id: 44, addresses: ["kim@asc-test.ch"])

      expect(put).to have_been_requested.once
    end

    it "raises when the store access envelope is not an object" do
      stub_request(:get, "#{ApiHelpers::BASE}/domains/12/users/44/storeAccess")
        .to_return(status: 200, body: JSON.generate([{ "username" => "kim@asc-test.ch" }]))

      expect { client.users.store_access(domain_id: 12, user_id: 44) }
        .to raise_error(GrommunioAdminApi::ParseError, /data/)
    end

    it "refuses to revoke a blank address, which would target the collection path" do
      [nil, "", ".."].each do |address|
        expect do
          build_client(mode: :full_write).users.revoke_store_access(domain_id: 12, user_id: 44, address: address)
        end.to raise_error(ArgumentError, /mail address/)
      end

      expect_no_http_requests
    end

    it "revokes one address and percent-encodes it into the path" do
      delete = stub_write(:delete, "/domains/12/users/44/storeAccess/kim%2Btest%40asc-test.ch")

      build_client(mode: :full_write).users
                                     .revoke_store_access(domain_id: 12, user_id: 44, address: "kim+test@asc-test.ch")

      expect(delete).to have_been_requested.once
    end
  end
end

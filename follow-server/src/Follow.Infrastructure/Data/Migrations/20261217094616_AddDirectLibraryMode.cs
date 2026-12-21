using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Follow.Infrastructure.Data.Migrations
{
    /// <inheritdoc />
    public partial class AddDirectLibraryMode : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropIndex(
                name: "UX_Tracks_ContentSha256",
                table: "Tracks");

            migrationBuilder.AddColumn<string>(
                name: "AudioStorageKind",
                table: "Tracks",
                type: "character varying(32)",
                maxLength: 32,
                nullable: false,
                defaultValue: "ManagedObject");

            migrationBuilder.AddColumn<DateTime>(
                name: "ExternalFileModifiedAt",
                table: "Tracks",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "ExternalRelativePath",
                table: "Tracks",
                type: "character varying(1024)",
                maxLength: 1024,
                nullable: true);

            migrationBuilder.AddColumn<DateTime>(
                name: "MissingSince",
                table: "Tracks",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.CreateTable(
                name: "LibrarySyncRuns",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    Trigger = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    RequestedByUserId = table.Column<Guid>(type: "uuid", nullable: true),
                    FullRescan = table.Column<bool>(type: "boolean", nullable: false),
                    Status = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    ScannedFiles = table.Column<int>(type: "integer", nullable: false),
                    AddedTracks = table.Column<int>(type: "integer", nullable: false),
                    UpdatedTracks = table.Column<int>(type: "integer", nullable: false),
                    MovedTracks = table.Column<int>(type: "integer", nullable: false),
                    MarkedMissingTracks = table.Column<int>(type: "integer", nullable: false),
                    RestoredTracks = table.Column<int>(type: "integer", nullable: false),
                    IgnoredFiles = table.Column<int>(type: "integer", nullable: false),
                    FailedFiles = table.Column<int>(type: "integer", nullable: false),
                    ErrorSummary = table.Column<string>(type: "character varying(2048)", maxLength: 2048, nullable: true),
                    StartedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    CompletedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    CreatedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    UpdatedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_LibrarySyncRuns", x => x.Id);
                    table.ForeignKey(
                        name: "FK_LibrarySyncRuns_Users_RequestedByUserId",
                        column: x => x.RequestedByUserId,
                        principalTable: "Users",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.SetNull);
                });

            migrationBuilder.CreateIndex(
                name: "IX_Tracks_ContentSha256",
                table: "Tracks",
                column: "ContentSha256",
                unique: true,
                filter: "\"ContentSha256\" IS NOT NULL AND \"AudioStorageKind\" = 'ManagedObject'");

            migrationBuilder.CreateIndex(
                name: "IX_Tracks_MissingSince",
                table: "Tracks",
                column: "MissingSince");

            migrationBuilder.CreateIndex(
                name: "UX_Tracks_ExternalRelativePath",
                table: "Tracks",
                column: "ExternalRelativePath",
                unique: true,
                filter: "\"AudioStorageKind\" = 'ExternalLibrary' AND \"ExternalRelativePath\" IS NOT NULL");

            migrationBuilder.CreateIndex(
                name: "IX_LibrarySyncRuns_CreatedAt",
                table: "LibrarySyncRuns",
                column: "CreatedAt");

            migrationBuilder.CreateIndex(
                name: "IX_LibrarySyncRuns_RequestedByUserId",
                table: "LibrarySyncRuns",
                column: "RequestedByUserId");

            migrationBuilder.CreateIndex(
                name: "IX_LibrarySyncRuns_Status",
                table: "LibrarySyncRuns",
                column: "Status");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "LibrarySyncRuns");

            migrationBuilder.DropIndex(
                name: "IX_Tracks_ContentSha256",
                table: "Tracks");

            migrationBuilder.DropIndex(
                name: "IX_Tracks_MissingSince",
                table: "Tracks");

            migrationBuilder.DropIndex(
                name: "UX_Tracks_ExternalRelativePath",
                table: "Tracks");

            migrationBuilder.DropColumn(
                name: "AudioStorageKind",
                table: "Tracks");

            migrationBuilder.DropColumn(
                name: "ExternalFileModifiedAt",
                table: "Tracks");

            migrationBuilder.DropColumn(
                name: "ExternalRelativePath",
                table: "Tracks");

            migrationBuilder.DropColumn(
                name: "MissingSince",
                table: "Tracks");

            migrationBuilder.CreateIndex(
                name: "UX_Tracks_ContentSha256",
                table: "Tracks",
                column: "ContentSha256",
                unique: true,
                filter: "\"ContentSha256\" IS NOT NULL");
        }
    }
}

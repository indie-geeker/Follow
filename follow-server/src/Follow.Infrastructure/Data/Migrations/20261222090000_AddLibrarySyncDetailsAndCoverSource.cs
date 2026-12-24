using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Follow.Infrastructure.Data.Migrations
{
    /// <inheritdoc />
    public partial class AddLibrarySyncDetailsAndCoverSource : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(
                name: "IgnoredDetailsJson",
                table: "LibrarySyncRuns",
                type: "jsonb",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "PendingMissingPathsJson",
                table: "LibrarySyncRuns",
                type: "jsonb",
                nullable: true);

            migrationBuilder.AddColumn<int>(
                name: "PendingMissingTracks",
                table: "LibrarySyncRuns",
                type: "integer",
                nullable: false,
                defaultValue: 0);

            migrationBuilder.AddColumn<bool>(
                name: "AlbumArtistTagged",
                table: "Tracks",
                type: "boolean",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "CoverSource",
                table: "Tracks",
                type: "character varying(16)",
                maxLength: 16,
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "FolderCoverSignature",
                table: "Tracks",
                type: "character varying(64)",
                maxLength: 64,
                nullable: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "FolderCoverSignature",
                table: "Tracks");

            migrationBuilder.DropColumn(
                name: "CoverSource",
                table: "Tracks");

            migrationBuilder.DropColumn(
                name: "AlbumArtistTagged",
                table: "Tracks");

            migrationBuilder.DropColumn(
                name: "PendingMissingTracks",
                table: "LibrarySyncRuns");

            migrationBuilder.DropColumn(
                name: "PendingMissingPathsJson",
                table: "LibrarySyncRuns");

            migrationBuilder.DropColumn(
                name: "IgnoredDetailsJson",
                table: "LibrarySyncRuns");
        }
    }
}

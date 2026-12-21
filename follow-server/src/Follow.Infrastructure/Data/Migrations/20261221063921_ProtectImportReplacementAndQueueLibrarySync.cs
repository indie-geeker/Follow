using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Follow.Infrastructure.Data.Migrations
{
    /// <inheritdoc />
    public partial class ProtectImportReplacementAndQueueLibrarySync : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(
                name: "ExpectedReplacementAudioVersion",
                table: "MusicImportReviewGroups",
                type: "character varying(64)",
                maxLength: 64,
                nullable: true);

            migrationBuilder.CreateIndex(
                name: "UX_LibrarySyncRuns_Queued",
                table: "LibrarySyncRuns",
                column: "Status",
                unique: true,
                filter: "\"Status\" = 'Queued'");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropIndex(
                name: "UX_LibrarySyncRuns_Queued",
                table: "LibrarySyncRuns");

            migrationBuilder.DropColumn(
                name: "ExpectedReplacementAudioVersion",
                table: "MusicImportReviewGroups");
        }
    }
}

using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Follow.Infrastructure.Data.Migrations
{
    /// <inheritdoc />
    public partial class RestoreManagedTrackHashIndex : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.RenameIndex(
                name: "IX_Tracks_ContentSha256",
                table: "Tracks",
                newName: "UX_Tracks_ContentSha256");

            migrationBuilder.CreateIndex(
                name: "IX_Tracks_ContentSha256",
                table: "Tracks",
                column: "ContentSha256");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropIndex(
                name: "IX_Tracks_ContentSha256",
                table: "Tracks");

            migrationBuilder.RenameIndex(
                name: "UX_Tracks_ContentSha256",
                table: "Tracks",
                newName: "IX_Tracks_ContentSha256");
        }
    }
}

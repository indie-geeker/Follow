using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Follow.Infrastructure.Data.Migrations
{
    /// <inheritdoc />
    public partial class AddCatalogMetadataAndIndexes : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropIndex(
                name: "IX_Tracks_AlbumId",
                table: "Tracks");

            migrationBuilder.DropIndex(
                name: "IX_PlayHistories_UserId",
                table: "PlayHistories");

            migrationBuilder.DropIndex(
                name: "IX_Albums_ArtistId",
                table: "Albums");

            migrationBuilder.AddColumn<int>(
                name: "DiscNumber",
                table: "Tracks",
                type: "integer",
                nullable: true);

            migrationBuilder.AddColumn<int>(
                name: "TrackNumber",
                table: "Tracks",
                type: "integer",
                nullable: true);

            migrationBuilder.CreateIndex(
                name: "IX_Tracks_AlbumId_DiscNumber_TrackNumber",
                table: "Tracks",
                columns: new[] { "AlbumId", "DiscNumber", "TrackNumber" });

            migrationBuilder.CreateIndex(
                name: "IX_Tracks_CreatedAt_Id",
                table: "Tracks",
                columns: new[] { "CreatedAt", "Id" });

            migrationBuilder.CreateIndex(
                name: "IX_Tracks_ExactDurationMilliseconds",
                table: "Tracks",
                column: "ExactDurationMilliseconds");

            migrationBuilder.CreateIndex(
                name: "IX_PlayHistories_UserId_PlayedAt",
                table: "PlayHistories",
                columns: new[] { "UserId", "PlayedAt" });

            migrationBuilder.Sql("""
                DELETE FROM "PlayHistories" ph
                USING (
                    SELECT "Id",
                           ROW_NUMBER() OVER (PARTITION BY "UserId", "TrackId" ORDER BY "PlayedAt" DESC, "Id" DESC) AS rn
                    FROM "PlayHistories"
                ) dup
                WHERE ph."Id" = dup."Id" AND dup.rn > 1;
                """);

            migrationBuilder.CreateIndex(
                name: "UX_PlayHistories_UserId_TrackId",
                table: "PlayHistories",
                columns: new[] { "UserId", "TrackId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_Artists_Name",
                table: "Artists",
                column: "Name");

            migrationBuilder.CreateIndex(
                name: "IX_Albums_ArtistId_Title",
                table: "Albums",
                columns: new[] { "ArtistId", "Title" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropIndex(
                name: "IX_Tracks_AlbumId_DiscNumber_TrackNumber",
                table: "Tracks");

            migrationBuilder.DropIndex(
                name: "IX_Tracks_CreatedAt_Id",
                table: "Tracks");

            migrationBuilder.DropIndex(
                name: "IX_Tracks_ExactDurationMilliseconds",
                table: "Tracks");

            migrationBuilder.DropIndex(
                name: "IX_PlayHistories_UserId_PlayedAt",
                table: "PlayHistories");

            migrationBuilder.DropIndex(
                name: "UX_PlayHistories_UserId_TrackId",
                table: "PlayHistories");

            migrationBuilder.DropIndex(
                name: "IX_Artists_Name",
                table: "Artists");

            migrationBuilder.DropIndex(
                name: "IX_Albums_ArtistId_Title",
                table: "Albums");

            migrationBuilder.DropColumn(
                name: "DiscNumber",
                table: "Tracks");

            migrationBuilder.DropColumn(
                name: "TrackNumber",
                table: "Tracks");

            migrationBuilder.CreateIndex(
                name: "IX_Tracks_AlbumId",
                table: "Tracks",
                column: "AlbumId");

            migrationBuilder.CreateIndex(
                name: "IX_PlayHistories_UserId",
                table: "PlayHistories",
                column: "UserId");

            migrationBuilder.CreateIndex(
                name: "IX_Albums_ArtistId",
                table: "Albums",
                column: "ArtistId");
        }
    }
}

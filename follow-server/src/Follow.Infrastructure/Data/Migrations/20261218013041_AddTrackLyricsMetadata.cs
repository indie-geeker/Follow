using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Follow.Infrastructure.Data.Migrations
{
    /// <inheritdoc />
    public partial class AddTrackLyricsMetadata : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(
                name: "LyricsFormat",
                table: "Tracks",
                type: "text",
                nullable: true);

            migrationBuilder.AddColumn<bool>(
                name: "LyricsInstrumental",
                table: "Tracks",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AddColumn<DateTime>(
                name: "LyricsLastAttemptedAt",
                table: "Tracks",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "LyricsSource",
                table: "Tracks",
                type: "text",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "StagedSidecarLyrics",
                table: "MusicImportItems",
                type: "text",
                nullable: true);

            migrationBuilder.Sql("""
                UPDATE "Tracks" SET "LyricsSource" = 'manual' WHERE "LyricsUrl" IS NOT NULL;
                """);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "LyricsFormat",
                table: "Tracks");

            migrationBuilder.DropColumn(
                name: "LyricsInstrumental",
                table: "Tracks");

            migrationBuilder.DropColumn(
                name: "LyricsLastAttemptedAt",
                table: "Tracks");

            migrationBuilder.DropColumn(
                name: "LyricsSource",
                table: "Tracks");

            migrationBuilder.DropColumn(
                name: "StagedSidecarLyrics",
                table: "MusicImportItems");
        }
    }
}

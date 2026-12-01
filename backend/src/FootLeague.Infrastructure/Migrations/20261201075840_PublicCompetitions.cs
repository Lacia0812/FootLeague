using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace FootLeague.Infrastructure.Migrations
{
    /// <inheritdoc />
    public partial class PublicCompetitions : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "published_at",
                table: "competitions",
                type: "timestamp with time zone",
                nullable: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "published_at",
                table: "competitions");
        }
    }
}

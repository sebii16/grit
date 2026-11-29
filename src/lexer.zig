const std = @import("std");
const logger = @import("logger.zig");
const colors = @import("colors.zig");

pub const TokenType = enum {
    eof,
    newline,
    assign,
    eq,
    neq,
    gt,
    lt,
    lte,
    gte,
    lbrace,
    rbrace,
    comment,
    string,
    ident,
    directive,
    lparen,
    rparen,
    comma,
    bang,
    lbracket,
    rbracket,
    at,
    invalid,
};

pub const Token = struct {
    type: TokenType,
    value: []const u8,
};

pub const Lexer = struct {
    src: []const u8,
    start: usize = 0,
    pos: usize = 0,
    line: u32 = 1,

    pub fn next(self: *Lexer) !Token {
        while (true) {
            self.start = self.pos;

            const c = self.advance() orelse return self.makeToken(.eof);

            switch (c) {
                ' ', '\t', '\r' => continue,
                '\n' => {
                    self.line += 1;
                    return self.makeToken(.newline);
                },
                '#' => self.skipComment(),
                '{' => return self.makeToken(.lbrace),
                '}' => return self.makeToken(.rbrace),
                '(' => return self.makeToken(.lparen),
                ')' => return self.makeToken(.rparen),
                '[' => return self.makeToken(.lbracket),
                ']' => return self.makeToken(.rbracket),
                ',' => return self.makeToken(.comma),
                '=' => return self.makeToken(if (self.match('=')) .eq else .assign),
                '!' => return self.makeToken(if (self.match('=')) .neq else .bang),
                '<' => return self.makeToken(if (self.match('=')) .lte else .lt),
                '>' => return self.makeToken(if (self.match('=')) .gte else .gt),
                '@' => return self.makeDirective(),
                '\'', '"' => return self.makeString(c),
                else => {
                    if (isIdentChar(c)) return self.makeIdent();

                    if (c > 127) {
                        logger.syntax(self.line, "unexpected non-ASCII character", .{});
                    } else {
                        logger.syntax(self.line, "unexpected character '{c}'", .{c});
                    }
                    return error.UnexpectedCharacter;
                },
            }
        }
    }

    fn match(self: *Lexer, expected: u8) bool {
        if (self.peek() != expected) return false;

        self.pos += 1;
        return true;
    }

    pub fn peek(self: *Lexer) ?u8 {
        if (self.pos >= self.src.len) return null;
        return self.src[self.pos];
    }

    fn advance(self: *Lexer) ?u8 {
        const c = self.peek() orelse return null;
        self.pos += 1;
        return c;
    }

    fn isIdentChar(c: u8) bool {
        return std.ascii.isAlphanumeric(c) or c == '_';
    }

    fn nextIdentifier(self: *Lexer) void {
        while (self.peek()) |c| {
            if (!isIdentChar(c)) break;
            self.pos += 1;
        }
    }

    fn makeToken(self: *Lexer, tt: TokenType) Token {
        return Token{ .type = tt, .value = self.src[self.start..self.pos] };
    }
    
    fn makeIdent(self: *Lexer) !Token {
        self.nextIdentifier();

        const ident = self.makeToken(.ident);
        
        if (!std.ascii.isAlphabetic(ident.value[0]) and ident.value[0] != '_') {
            logger.syntax(self.line, "declaration name must start with an alphabetic character or '_' starts with '{s}{c}{s}'", .{
                colors.get(.red_bold), ident.value[0], colors.get(.reset) 
            });
            return error.InvalidIdentifierName;
        }

        return ident;
    }

    fn makeDirective(self: *Lexer) !Token {
        if (self.peek()) |c| {
            if (!isIdentChar(c)) return self.makeToken(.at);
        }

        self.start += 1; // start after @
        self.nextIdentifier();

        return self.makeToken(.directive);
    }

    fn skipComment(self: *Lexer) void {
        while (self.peek()) |c| {
            if (c == '\n') break;
            self.pos += 1;
        }
    }
    
    fn makeString(self: *Lexer, quote: u8) !Token {
        self.start += 1; // start after the opening quote

        while (self.peek()) |c| {
            if (c == '\n') break;

            if (c == quote) {
                const tok = self.makeToken(.string);
                self.pos += 1;

                return tok;
            }
            self.pos += 1;
        }

        logger.syntax(self.line, "unterminated string", .{});
        return error.UnterminatedString;
    }
};

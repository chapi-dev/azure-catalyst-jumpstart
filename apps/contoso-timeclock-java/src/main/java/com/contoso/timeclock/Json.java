package com.contoso.timeclock;

import java.io.IOException;
import java.util.LinkedHashMap;
import java.util.Map;

import javax.servlet.http.HttpServletResponse;

import com.fasterxml.jackson.databind.ObjectMapper;

final class Json {
    // jackson-databind 2.9.8 is kept on purpose (published CVEs for the security chapter).
    static final ObjectMapper MAPPER = new ObjectMapper();

    private Json() { }

    static void write(HttpServletResponse resp, Object body) throws IOException {
        resp.setContentType("application/json");
        resp.setCharacterEncoding("UTF-8");
        MAPPER.writeValue(resp.getOutputStream(), body);
    }

    static void error(HttpServletResponse resp, int status, String message) throws IOException {
        resp.setStatus(status);
        Map<String, Object> body = new LinkedHashMap<String, Object>();
        body.put("error", message);
        write(resp, body);
    }
}

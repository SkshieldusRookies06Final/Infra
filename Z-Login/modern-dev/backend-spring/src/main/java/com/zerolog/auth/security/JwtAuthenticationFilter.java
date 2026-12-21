package com.zerolog.auth.security;

import com.zerolog.auth.domain.TokenPayload;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import lombok.RequiredArgsConstructor;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.authority.SimpleGrantedAuthority;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;
import java.util.ArrayList;
import java.util.List;

@Component
@RequiredArgsConstructor
public class JwtAuthenticationFilter extends OncePerRequestFilter {

    private final JwtTokenProvider tokenProvider;

    @Override
    protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response, FilterChain filterChain)
            throws ServletException, IOException {

        String authHeader = request.getHeader("Authorization");
        if (authHeader != null && authHeader.startsWith("Bearer ")) {
            String token = authHeader.substring(7);
            TokenPayload payload = tokenProvider.validateAndExtractPayload(token);

            if (payload != null) {
                List<SimpleGrantedAuthority> authorities = new ArrayList<>();
                // 1. Role 부여 (ROLE_ 접두사)
                if (payload.getRole() != null) {
                    authorities.add(new SimpleGrantedAuthority(payload.getRole()));
                }
                // 2. 세부 권한 스코프 부여 (SCOPE_<permission> 최소 권한 원칙)
                if (payload.getPermissions() != null) {
                    for (String perm : payload.getPermissions()) {
                        authorities.add(new SimpleGrantedAuthority("SCOPE_" + perm));
                    }
                }

                UsernamePasswordAuthenticationToken authentication =
                        new UsernamePasswordAuthenticationToken(payload, null, authorities);

                SecurityContextHolder.getContext().setAuthentication(authentication);
            }
        }

        filterChain.doFilter(request, response);
    }
}
